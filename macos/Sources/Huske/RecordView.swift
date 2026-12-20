// Now: what is being recorded, as it happens.
//
// One stage, no cards. Idle, it is a quiet "ready". Live, it reads top to
// bottom like the moment itself: what this is (the meeting, who is in it),
// how long it has run, the line (the live level, drawn as a single trace
// that settles flat as it moves into the past), and the last few things
// said, in the reading face. Recording controls live in the toolbar, so
// none are repeated here. Everything mechanical (chunks, the queue, levels
// in dB, memory, the event log, the mid-session switches) sits in the
// inspector behind the ⓘ.

import AppKit
import HuskeKit
import SwiftUI

struct RecordView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        Group {
            if model.engineUnusable {
                EngineUnusableView()
            } else if model.engineOutdated {
                EngineOutdatedView()
            } else if model.engineProbing, case .idle = session.phase {
                LaunchingView(title: "Checking the engine", status: "Making sure Huske can run it.", cancellable: false)
            } else {
                switch session.phase {
                case .idle:
                    IdleView()
                case .launching(let status):
                    LaunchingView(title: "Starting to record", status: status)
                case .active(let attached):
                    if let snapshot = session.snapshot {
                        ActiveSessionView(snapshot: snapshot, attached: attached)
                    } else {
                        LaunchingView(title: "Starting to record", status: "Connecting to the session…")
                    }
                case .failed(let message):
                    FailedView(message: message)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
    }
}

// MARK: - engine outdated

struct EngineOutdatedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        EngineProblemLayout(
            title: "Your huske engine needs an update",
            detail: Text(
                "huske \(model.capabilities?.version ?? "?") at "
                    + "\(model.binaryURL?.path ?? "?") predates app control."),
            footnote: "Transcripts and Doctor still work with this engine version."
        ) {
            EngineSetupActions(kind: .upgrade)
                .frame(maxWidth: 480)
        }
    }
}

// MARK: - engine unusable

/// The engine is selected but will not execute — a checkout whose virtualenv
/// was rebuilt, a half-removed tool install, a pinned path that moved.
///
/// This used to render as "needs an update", which sent people to an upgrade
/// button that upgrades a *different* engine and leaves this screen exactly
/// where it was. Nothing here offers an upgrade: the only things that end this
/// state are switching engines, repointing, or repairing the install.
struct EngineUnusableView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        EngineProblemLayout(
            title: "Huske can't run this engine",
            detail: detail,
            footnote: footnote
        ) {
            EngineRepairActions()
                .frame(maxWidth: 480)
        }
    }

    private var detail: Text {
        let path = model.engineFailurePath ?? "?"
        let reason = model.engineFailureReason ?? "It would not start."
        return Text(path).font(.code(12)) + Text("\n\(reason)")
    }

    private var footnote: String {
        switch model.engineProvenance {
        case .sourceCheckout:
            return "Rebuild a checkout with `uv pip install -e \".[dev]\"` in the repo, "
                + "or switch to an installed engine above."
        case .managed(let manager):
            return "Reinstalling with \(manager.displayName) also repairs it."
        case .unknown:
            return "Install a fresh engine with uv or Homebrew, then Check Again."
        }
    }
}

// MARK: - shared problem layout

/// One frame for every "the engine is not usable yet" screen, so the three of
/// them cannot drift into three different designs.
struct EngineProblemLayout<Actions: View>: View {
    let title: String
    let detail: Text
    let footnote: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            QuietMark()
            Text(title)
                .font(.ui(17, .semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .padding(.top, 18)
            detail
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .lineSpacing(3)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .frame(maxWidth: 480)
                .padding(.top, 6)
            actions
                .padding(.top, 22)
            Spacer(minLength: 24)
            // Markdown, so a command in backticks is set as code.
            Text(LocalizedStringKey(footnote))
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .padding(.bottom, 22)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The mark at rest: no light, every line in quiet ink. What the screen shows
/// when nothing is happening yet.
struct QuietMark: View {
    var size: CGFloat = 46
    /// Breathes gently while something is on its way (starting, checking).
    var breathing = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MarkGlyph(lit: false, lineColor: Theme.ink3)
            .frame(width: size, height: size)
            .phaseAnimator([false, true]) { mark, dim in
                mark.opacity(breathing && !reduceMotion && dim ? 0.45 : 1)
            } animation: { _ in
                .easeInOut(duration: 1.1)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - idle

struct IdleView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("Now", subtitle: "Nothing is recording")
                .padding(.top, 14)
            Spacer(minLength: 24)
            VStack(spacing: 0) {
                QuietMark()
                Text("Ready when you are")
                    .font(.ui(17, .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.top, 18)
                Text(sources)
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                KeyHint()
                    .padding(.top, 16)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 24)
            // A rare repair, so a quiet link rather than a second action.
            Button("Recover Audio Left by a Crash…") { model.runRecover() }
                .buttonStyle(LinkButtonStyle(fontSize: 12, tint: Theme.ink3, hoverTint: Theme.ink2))
                .help("Transcribe audio a previous session recorded but never finished")
                .frame(maxWidth: .infinity)
                .padding(.bottom, 20)
        }
        .padding(.horizontal, 28)
        .onAppear {
            if model.devicesReport == nil { model.refreshDevices() }
        }
    }

    /// What a recording would capture, in words.
    private var sources: String {
        let device = model.devicesReport.flatMap { report in
            report.devices.first { $0.index == report.resolvedIndex }?.name
        }
        return "\(device ?? "Your microphone"), and what your Mac plays"
    }
}

/// "⌘R to record · ⌘. to stop", with the keys set as keys.
struct KeyHint: View {
    var body: some View {
        HStack(spacing: 5) {
            key("⌘R")
            Text("to record ·")
            key("⌘.")
            Text("to stop")
        }
        .font(.ui(12))
        .foregroundStyle(Theme.ink3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Command R to record, Command period to stop")
    }

    private func key(_ text: String) -> some View {
        Text(text)
            .font(.ui(11.5, .medium))
            .foregroundStyle(Theme.ink2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusXS + 1, style: .continuous)
                    .fill(Theme.well)
            )
    }
}

// MARK: - launching

struct LaunchingView: View {
    @Environment(AppModel.self) private var model
    var title: String
    let status: String
    var cancellable = true

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            QuietMark(breathing: true)
            Text(title)
                .font(.ui(17, .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.top, 18)
            Text(Sentence.capitalized(status))
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .padding(.top, 4)
            if cancellable {
                Text("The speech model takes about 30 seconds to load.")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink3)
                    .padding(.top, 10)
                Button("Cancel") { model.session.cancelLaunch() }
                    .buttonStyle(SecondaryButtonStyle())
                    .padding(.top, 20)
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The engine's status and warning lines are lowercase fragments
/// ("loading model…"); on screen they read as sentences.
enum Sentence {
    static func capitalized(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        // "iPhone", "iCloud": a lowercase first letter that is the name.
        if text.hasPrefix("iP") || text.hasPrefix("iC") { return text }
        return first.uppercased() + text.dropFirst()
    }
}

// MARK: - failed

struct FailedView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.err)
                .accessibilityHidden(true)
            Text("The recording stopped unexpectedly")
                .font(.ui(17, .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.top, 14)
            Text("What the engine said:")
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .padding(.top, 4)
            Text(message)
                .font(.code(11.5))
                .foregroundStyle(Theme.ink2)
                .lineSpacing(3)
                .lineLimit(10)
                .textSelection(.enabled)
                .frame(maxWidth: 520, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous)
                        .fill(Theme.well)
                )
                .padding(.top, 14)
            HStack(spacing: 8) {
                Button("Check Setup") {
                    model.session.dismissFailure()
                    model.showSettings(.engine)
                    model.runDoctor()
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("Dismiss") { model.session.dismissFailure() }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Try Again") {
                    model.session.dismissFailure()
                    model.startRecording()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 20)
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - active session

struct ActiveSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    @Environment(\.nowPreviewShowsDetails) private var previewShowsDetails
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let snapshot: ControlSnapshot
    let attached: Bool

    @AppStorage("now.showsDetails") private var showsDetails = false
    @State private var said = LiveSaid.preview ?? LiveSaid()

    var body: some View {
        if rendering {
            HStack(spacing: 0) {
                stage
                if previewShowsDetails {
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    SessionDetails(snapshot: snapshot)
                        .frame(width: 290)
                }
            }
        } else {
            stage
                .inspector(isPresented: Binding(
                    get: { showsDetails || previewShowsDetails },
                    set: { showsDetails = $0 })
                ) {
                    SessionDetails(snapshot: snapshot)
                        .inspectorColumnWidth(min: 260, ideal: 290, max: 380)
                        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
                        .modifier(HiddenToolbarBackground())
                }
                .task(id: snapshot.lastSavedPath) { await absorbLatest() }
        }
    }

    private func absorbLatest() async {
        guard let path = snapshot.lastSavedPath else { return }
        let next = await LiveSaid.absorbing(path: path, sessionId: snapshot.sessionId, into: said)
        guard next != said else { return }
        withAnimation(reduceMotion ? nil : Theme.settle) { said = next }
    }

    // MARK: stage

    private var stage: some View {
        FillingScroll {
            VStack(spacing: 0) {
                PageTitle(title, subtitle: meta) {
                    HStack(spacing: 6) {
                        MicrophoneMenu(snapshot: snapshot)
                        IconButton(
                            symbol: "info.circle",
                            help: showsDetails ? "Hide session details" : "Show session details",
                            active: showsDetails || previewShowsDetails
                        ) {
                            showsDetails.toggle()
                        }
                    }
                }
                .padding(.top, 14)

                if !snapshot.warnings.isEmpty {
                    SessionNotices(warnings: snapshot.warnings)
                        .padding(.top, 16)
                }

                Spacer(minLength: 36)
                core
                Spacer(minLength: 36)
                SaidColumn(
                    said: said,
                    upTo: upTo,
                    firstChunk: snapshot.currentChunkSeq <= 1,
                    waitingForSpeech: snapshot.chunkStartedAt == nil)
                    .padding(.bottom, 26)
            }
            .padding(.horizontal, 28)
        }
    }

    private var core: some View {
        VStack(spacing: 0) {
            SessionClock(
                startedAt: snapshot.sessionStartedAt,
                endedAt: model.session.stopRequestedAt,
                font: .figures(68, .light),
                tint: snapshot.paused || snapshot.stopping ? Theme.ink3 : Theme.ink,
                kerning: -1.6)
            HStack(spacing: 7) {
                BreathingDot(
                    color: stateColor,
                    breathing: snapshot.recording && !snapshot.paused && !snapshot.stopping)
                Text(stateText)
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
            }
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            LiveTrace(snapshot: snapshot)
                .frame(height: 64)
                .frame(maxWidth: 660)
                .padding(.top, 26)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: words

    /// The meeting's name when the engine matched one, else when it began.
    private var title: String {
        if let title = said.title { return title }
        guard let start = snapshot.sessionStartedAt else { return "Recording" }
        return "Recording \(start.formatted(date: .omitted, time: .shortened))"
    }

    /// "Google Meet · with Ana and Marta · started 10:02".
    private var meta: String {
        var parts: [String] = []
        if let service = callService { parts.append(service) }
        let people = LiveSaid.peopleLine(said.people)
        if !people.isEmpty { parts.append("with \(people)") }
        if let start = snapshot.sessionStartedAt {
            let time = start.formatted(date: .omitted, time: .shortened)
            parts.append(attached ? "started \(time), outside the app" : "started \(time)")
        } else if attached {
            parts.append("started outside the app")
        }
        return Sentence.capitalized(parts.joined(separator: " · "))
    }

    /// The call app, read from the calendar event the engine named.
    private var callService: String? {
        guard let title = said.title else { return nil }
        let meeting = model.calendar.meetings.first { $0.displayTitle == title }
        return LiveSaid.callService(meeting?.joinURL)
    }

    private var upTo: String? {
        guard let until = said.transcribedUntil, let start = snapshot.sessionStartedAt else { return nil }
        let text = "Transcribed up to \(SessionClock.format(until.timeIntervalSince(start)))"
        return snapshot.queueDepth > 0 ? text + " · more on the way" : text
    }

    private var stateText: String {
        if snapshot.stopping { return "Finishing. Transcribing what's left." }
        if snapshot.paused { return "Paused. Nothing is being recorded." }
        guard snapshot.recording else { return "Connecting…" }
        return snapshot.warnings["system_audio"] != nil
            ? "Recording your microphone"
            : "Recording your microphone and what your Mac plays"
    }

    private var stateColor: Color {
        if snapshot.stopping { return Theme.warn }
        if snapshot.paused || !snapshot.recording { return Theme.ink3 }
        return Theme.signal
    }
}

/// Fills the pane when there is room; scrolls when the window is shorter than
/// the stage. A stage that only fills would push the split view taller than
/// its window (the sidebar then drew blank and the top was cut off).
private struct FillingScroll<Content: View>: View {
    @Environment(\.screenRendering) private var rendering
    @ViewBuilder var content: Content

    var body: some View {
        if rendering {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geo in
                ScrollView {
                    content.frame(minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

struct BreathingDot: View {
    let color: Color
    let breathing: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .phaseAnimator([false, true]) { dot, dim in
                dot.opacity(breathing && !reduceMotion && dim ? 0.35 : 1)
            } animation: { _ in
                .easeInOut(duration: 1.2)
            }
            .accessibilityHidden(true)
    }
}

struct SessionClock: View {
    let startedAt: Date?
    let endedAt: Date?
    var font: Font = .figures(13, .medium)
    var tint: Color = Theme.ink2
    var kerning: CGFloat = 0
    var showsHelp = true

    @ViewBuilder
    var body: some View {
        if let startedAt {
            if let endedAt {
                clockText(at: endedAt, startedAt: startedAt)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    clockText(at: context.date, startedAt: startedAt)
                }
            }
        }
    }

    private func clockText(at date: Date, startedAt: Date) -> some View {
        Text(Self.format(date.timeIntervalSince(startedAt)))
            .font(font)
            .kerning(kerning)
            .foregroundStyle(tint)
            .help(showsHelp ? (endedAt == nil ? "Session duration" : "Recorded duration") : "")
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - what was said

/// The last few lines of this session, gathered from the transcript files as
/// the engine saves them. The text arrives a chunk at a time, when each
/// stretch of speech is transcribed, never word by word, and the screen says
/// how far it has got.
struct LiveSaid: Equatable, Sendable {
    struct Line: Identifiable, Equatable {
        let id: String
        let who: String
        let text: String
    }

    /// Runs per chunk, by chunk number.
    var chunks: [Int: [TranscriptRun]] = [:]
    var title: String?
    var attendees: [String] = []
    var transcribedUntil: Date?

    /// Seeded by the offscreen renderer, which cannot run the loading task.
    nonisolated(unsafe) static var preview: LiveSaid?

    /// The newest lines, oldest first.
    var lines: [Line] {
        let all = chunks.keys.sorted().flatMap { seq in
            (chunks[seq] ?? []).compactMap { run -> Line? in
                let text = run.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, run.source != .micEcho else { return nil }
                return Line(id: "\(seq)-\(run.index)", who: Self.who(run), text: text)
            }
        }
        return Array(all.suffix(3))
    }

    /// Who is in it: the names the call app showed, else the invite list.
    var people: [String] {
        var names: [String] = []
        for seq in chunks.keys.sorted() {
            for run in chunks[seq] ?? [] {
                if let speaker = run.speaker, !names.contains(speaker) { names.append(speaker) }
            }
        }
        return names.isEmpty ? attendees : names
    }

    mutating func absorb(_ doc: TranscriptDocument) {
        chunks[doc.meta.chunkSeq] = doc.runs
        if let meeting = doc.meta.meetingTitle { title = meeting }
        if !doc.meta.meetingAttendees.isEmpty { attendees = doc.meta.meetingAttendees }
        if let end = doc.meta.endTime, end > (transcribedUntil ?? .distantPast) {
            transcribedUntil = end
        }
    }

    /// Reads the newly saved chunk off the main thread. The first time, it
    /// also picks up this session's two chunks before it, so a window opened
    /// mid-meeting is not blank.
    static func absorbing(path: String, sessionId: String, into current: LiveSaid) async -> LiveSaid {
        await Task.detached(priority: .utility) {
            var next = current
            let url = URL(fileURLWithPath: path)
            let urls = current.chunks.isEmpty ? earlierChunks(before: url, limit: 2) + [url] : [url]
            for url in urls {
                guard let text = try? String(contentsOf: url, encoding: .utf8),
                      let doc = TranscriptParser.parse(text)
                else { continue }
                if !doc.meta.sessionId.isEmpty, !sessionId.isEmpty, doc.meta.sessionId != sessionId { continue }
                next.absorb(doc)
            }
            return next
        }.value
    }

    private static func earlierChunks(before url: URL, limit: Int) -> [URL] {
        let folder = url.deletingLastPathComponent()
        guard let info = TranscriptParser.parseFilename(url.lastPathComponent),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return [] }
        let earlier = names.compactMap { name -> (Int, URL)? in
            guard name.hasSuffix(".md"), let other = TranscriptParser.parseFilename(name),
                  other.sessionId8 == info.sessionId8, other.chunkSeq < info.chunkSeq
            else { return nil }
            return (other.chunkSeq, folder.appendingPathComponent(name))
        }
        return earlier.sorted { $0.0 < $1.0 }.suffix(limit).map(\.1)
    }

    /// The speaker's name, else which side of the call.
    static func who(_ run: TranscriptRun) -> String {
        if let speaker = run.speaker { return speaker.split(separator: " ").first.map(String.init) ?? speaker }
        switch run.source {
        case .mic: return "You"
        case .system: return "Remote"
        case .micEcho: return "Echo"
        case .unknown: return ""
        }
    }

    /// "Ana and Marta", "Ana, Marta and Rui", "Ana, Marta, Rui and 2 others".
    static func peopleLine(_ names: [String]) -> String {
        let first = names.map { $0.split(separator: " ").first.map(String.init) ?? $0 }
        switch first.count {
        case 0: return ""
        case 1: return first[0]
        case 2...3: return first.dropLast().joined(separator: ", ") + " and " + first[first.count - 1]
        default: return first.prefix(3).joined(separator: ", ") + " and \(first.count - 3) others"
        }
    }

    /// The call app behind a meeting link, in its own name.
    static func callService(_ url: URL?) -> String? {
        guard let host = url?.host?.lowercased() else { return nil }
        if host.hasSuffix("meet.google.com") { return "Google Meet" }
        if host.hasSuffix("zoom.us") || host.hasSuffix("zoom.com") { return "Zoom" }
        if host.hasSuffix("teams.microsoft.com") || host.hasSuffix("teams.live.com") { return "Microsoft Teams" }
        if host.hasSuffix("discord.com") || host.hasSuffix("discord.gg") { return "Discord" }
        if host.hasSuffix("webex.com") { return "Webex" }
        if host.hasSuffix("facetime.apple.com") { return "FaceTime" }
        return nil
    }
}

/// The last lines, the newest in full ink and the older ones fading upward,
/// then how far the transcription has got.
private struct SaidColumn: View {
    let said: LiveSaid
    let upTo: String?
    let firstChunk: Bool
    let waitingForSpeech: Bool

    var body: some View {
        let lines = said.lines
        VStack(alignment: .leading, spacing: 12) {
            if lines.isEmpty {
                Text(placeholder)
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(lines) { line in
                        SaidLine(line: line, newest: line.id == lines.last?.id)
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 6)),
                                    removal: .opacity))
                    }
                }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(lines.count > 2 ? 0.25 : 1), location: 0),
                            .init(color: .black, location: 0.42),
                        ],
                        startPoint: .top,
                        endPoint: .bottom)
                }
                if let upTo {
                    Text(upTo)
                        .font(.figures(12))
                        .foregroundStyle(Theme.ink3)
                        .padding(.leading, SaidLine.gutter + SaidLine.gap)
                }
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private var placeholder: String {
        if waitingForSpeech { return "Listening. Lines appear here once someone speaks." }
        return firstChunk
            ? "The first lines take about 30 seconds while the speech model warms up."
            : "What's said appears here after each pause, once it's transcribed."
    }
}

private struct SaidLine: View {
    static let gutter: CGFloat = 64
    static let gap: CGFloat = 14

    let line: LiveSaid.Line
    let newest: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            Text(line.who)
                .font(.ui(12, .medium))
                .foregroundStyle(Theme.ink3)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: Self.gutter, alignment: .trailing)
            Text(line.text)
                .font(.reading(15.5))
                .lineSpacing(4)
                .foregroundStyle(newest ? Theme.ink : Theme.ink2)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - the line

/// The live level as one trace. The newest sound is on the right, at the
/// dot; as it moves left into the past it loses amplitude and settles into a
/// flat line. 30 fps while audio is moving, flat and still while paused or
/// under Reduce Motion.
struct LiveTrace: View {
    let snapshot: ControlSnapshot

    @State private var buffer = TraceBuffer()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.screenRendering) private var rendering

    private var moving: Bool {
        snapshot.recording && !snapshot.paused && !snapshot.stopping
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moving || reduceMotion || rendering)) { context in
            let trace: TraceBuffer.Trace = rendering
                ? TraceBuffer.preview
                : buffer.advance(
                    to: context.date,
                    db: moving ? max(snapshot.peakMicDb, snapshot.peakSystemDb) : -120)
            let flat = !moving || (reduceMotion && !rendering)
            let lit = moving
            Canvas { context, size in
                TraceDrawing.draw(trace, flat: flat, lit: lit, in: &context, size: size)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Live level")
        .accessibilityValue(moving ? "Recording" : "Not recording")
    }
}

private enum TraceDrawing {
    @MainActor
    static func draw(_ trace: TraceBuffer.Trace, flat: Bool, lit: Bool, in context: inout GraphicsContext, size: CGSize) {
        let mid = size.height / 2
        let right = size.width - 4
        let step: CGFloat = 2.2
        let reach = (size.height / 2) - 3

        var base = Path()
        base.move(to: CGPoint(x: 0, y: mid))
        base.addLine(to: CGPoint(x: size.width, y: mid))
        context.stroke(base, with: .color(Theme.hairline), lineWidth: 1)

        let samples = trace.samples
        let visible = min(samples.count, Int(right / step) + 1)
        var points: [CGPoint] = [CGPoint(x: 0, y: mid)]
        points.reserveCapacity(visible + 1)
        for j in stride(from: visible - 1, through: 0, by: -1) {
            let x = right - CGFloat(j) * step
            var y = mid
            if !flat {
                let level = samples[samples.count - 1 - j]
                let falloff = pow(Double(max(x, 0) / right), 2.4)
                let k = Double(trace.seq - j)
                let carrier = sin(k * 0.62) * 0.6 + sin(k * 0.21) * 0.4
                y = mid - reach * CGFloat(level * falloff * carrier)
            }
            points.append(CGPoint(x: x, y: y))
        }
        if points.count == 1 {
            points.append(CGPoint(x: right, y: mid))
        }

        // Through the midpoints, so the trace reads as a line, not a zigzag.
        var path = Path()
        path.move(to: points[0])
        for i in 1..<points.count {
            let previous = points[i - 1]
            let point = points[i]
            path.addQuadCurve(
                to: CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2),
                control: previous)
        }
        path.addLine(to: points[points.count - 1])
        context.stroke(
            path, with: .color(Theme.ink),
            style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

        let now = points[points.count - 1]
        let dot = Path(ellipseIn: CGRect(x: now.x - 3.6, y: now.y - 3.6, width: 7.2, height: 7.2))
        context.fill(dot, with: .color(lit ? Theme.signal : Theme.ink3))
    }
}

/// The trace's memory: the smoothed level, sampled 30 times a second. Lives
/// outside SwiftUI state, like `MeterEngine`: the timeline drives redraws and
/// this only advances on demand.
final class TraceBuffer {
    struct Trace: Sendable {
        let samples: [Double]
        /// How many samples were ever taken, so the shape travels with them.
        let seq: Int
    }

    static let capacity = 320
    private static let rate = 30.0

    /// Starts full and silent, so the line spans the width from the first
    /// frame instead of growing in from the right.
    private var samples = [Double](repeating: 0, count: capacity)
    private var seq = 0
    private var meter = SmoothedMeter(attackTau: 0.05, releaseTau: 0.22)
    private var last: Date?

    func advance(to now: Date, db: Double) -> Trace {
        meter.step(targetDb: db, now: now)
        guard let last else {
            self.last = now
            return Trace(samples: samples, seq: seq)
        }
        let due = Int(now.timeIntervalSince(last) * Self.rate)
        if due > 0 {
            for _ in 0..<min(due, Self.capacity) {
                samples.append(meter.level)
                seq += 1
            }
            if samples.count > Self.capacity {
                samples.removeFirst(samples.count - Self.capacity)
            }
            self.last = due > Self.capacity ? now : last.addingTimeInterval(Double(due) / Self.rate)
        }
        return Trace(samples: samples, seq: seq)
    }

    /// Someone talking, for the offscreen renderer.
    static let preview: Trace = {
        let samples = (0..<capacity).map { i -> Double in
            let t = Double(i)
            let phrase = max(0, sin(t * 0.045) * 0.8 + sin(t * 0.13) * 0.35)
            return min(1, 0.18 + phrase * 0.62)
        }
        return Trace(samples: samples, seq: capacity)
    }()
}

// MARK: - notices

/// The engine's warnings as quiet sentences, each with the way to fix it
/// when the app can do it.
struct SessionNotices: View {
    @Environment(AppModel.self) private var model
    let warnings: [String: String]

    /// The engine's words spell out the System Settings path for the CLI;
    /// here the button next to them does it.
    static let callNamesMessage = "Huske can't name who's talking in this call until macOS allows it."

    var body: some View {
        VStack(spacing: 8) {
            ForEach(warnings.sorted(by: { $0.key < $1.key }), id: \.key) { key, message in
                notice(key: key, message: message)
            }
        }
    }

    @ViewBuilder
    private func notice(key: String, message: String) -> some View {
        switch key {
        case "call_names":
            Notice(kind: .warning, text: Self.callNamesMessage, actionTitle: "Allow…") {
                model.accessibility.showGuide()
            }
        case "distill":
            Notice(kind: .warning, text: Sentence.capitalized(message), actionTitle: "Settings…") {
                model.showSettings(.transcription)
            }
        case "sync":
            Notice(kind: .warning, text: Sentence.capitalized(message), actionTitle: "Settings…") {
                model.showSettings(.sync)
            }
        default:
            Notice(kind: .warning, text: Sentence.capitalized(message))
        }
    }
}

// MARK: - microphone

struct MicrophoneMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    let snapshot: ControlSnapshot
    @State private var hovering = false

    var body: some View {
        if rendering {
            label
        } else {
            Menu {
                if let devices = model.session.devices {
                    ForEach(devices.devices) { device in
                        Button {
                            model.session.selectInputDevice(named: device.name)
                        } label: {
                            if device.index == devices.currentIndex {
                                Label(device.name, systemImage: "checkmark")
                            } else {
                                Text(device.name)
                            }
                        }
                    }
                    Divider()
                }
                Button("Refresh Devices") { model.session.refreshDevices() }
            } label: {
                label
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .hoverTracking($hovering)
            .motion(Theme.easeFast, value: hovering)
            .onAppear { model.session.refreshDevices() }
            .help("Switch the microphone. Takes effect right away.")
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: "mic")
                .font(.system(size: 11.5))
            Text(snapshot.inputDeviceName ?? "Microphone")
                .font(.ui(12.5))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(Theme.ink3)
        }
        .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous)
                .fill(hovering ? Theme.selection : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous))
    }
}

// MARK: - session details (the inspector)

/// Everything mechanical about the session, out of the stage's way.
struct SessionDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    let snapshot: ControlSnapshot

    var body: some View {
        Group {
            if rendering {
                content
            } else {
                ScrollView { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 24) {
            group("Levels") {
                LevelMeters(snapshot: snapshot)
            }
            group("Transcription") {
                VStack(alignment: .leading, spacing: 8) {
                    DetailRow(label: "Current piece", value: chunkValue)
                    DetailRow(
                        label: "Waiting",
                        value: snapshot.queueDepth == 0
                            ? "Nothing" : "\(snapshot.queueDepth) piece\(snapshot.queueDepth == 1 ? "" : "s")")
                    if !memory.isEmpty {
                        DetailRow(label: "Memory", value: memory)
                    }
                    if let name = snapshot.lastSavedName {
                        LastSavedLink(name: name, path: snapshot.lastSavedPath)
                            .padding(.top, 2)
                    }
                }
            }
            group("While recording") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(
                        get: { snapshot.screenshotsEnabled },
                        set: { _ in model.session.toggleScreenshots() }
                    )) {
                        DetailToggleLabel(
                            title: "Screenshots",
                            detail: snapshot.screenshotsEnabled
                                ? "\(snapshot.screenshotsCount) taken so far" : "One every few minutes")
                    }
                    .toggleStyle(.trailingSwitch)
                    Toggle(isOn: Binding(
                        get: { snapshot.distillEnabled },
                        set: { _ in model.session.toggleDistill() }
                    )) {
                        DetailToggleLabel(
                            title: "Cleanup",
                            detail: cleanupDetail,
                            warning: snapshot.warnings["distill"] != nil)
                    }
                    .toggleStyle(.trailingSwitch)
                    .help("Clean up each finished piece with a language model. Choose which in Settings.")
                }
            }
            group("Activity") {
                let events = Array(model.session.eventLog.suffix(40).reversed())
                VStack(alignment: .leading, spacing: 6) {
                    if events.isEmpty {
                        Text("Nothing yet")
                            .font(.ui(12))
                            .foregroundStyle(Theme.ink3)
                    }
                    ForEach(events) { event in
                        EventRow(event: event)
                    }
                }
            }
            Button("Open Transcripts Folder") { model.session.send(.openTranscripts) }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ListHeader(title)
            content()
        }
    }

    private var chunkValue: String {
        guard let started = snapshot.chunkStartedAt else { return "Waiting for speech" }
        let elapsed = SessionClock.format(Date().timeIntervalSince(started))
        return "No. \(snapshot.currentChunkSeq) · \(elapsed)"
    }

    private var memory: String {
        var parts: [String] = []
        if snapshot.asrRssMb > 0 { parts.append(String(format: "speech %.0f MB", snapshot.asrRssMb)) }
        if snapshot.distillRssMb > 0 { parts.append(String(format: "cleanup %.0f MB", snapshot.distillRssMb)) }
        if snapshot.engineRssMb > 0 { parts.append(String(format: "engine %.0f MB", snapshot.engineRssMb)) }
        return parts.joined(separator: " · ")
    }

    private var cleanupDetail: String {
        if let warning = snapshot.warnings["distill"] { return Sentence.capitalized(warning) }
        // v4 engines say where cleanup runs ("Apple Intelligence",
        // "Anthropic · claude-haiku-5-5"); older ones leave it empty.
        let label = snapshot.distillLabel.trimmingCharacters(in: .whitespaces)
        if snapshot.distillEnabled {
            return label.isEmpty ? "Fixing punctuation and misheard words" : "With \(label)"
        }
        return label.isEmpty ? "Fixes punctuation and misheard words" : "Uses \(label) when on"
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink2)
            Spacer(minLength: 8)
            Text(value)
                .font(.figures(12.5))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DetailToggleLabel: View {
    let title: String
    let detail: String
    var warning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink)
            Text(detail)
                .font(.ui(11.5))
                .foregroundStyle(warning ? Theme.warn : Theme.ink2)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LastSavedLink: View {
    let name: String
    let path: String?

    var body: some View {
        Button {
            if let path {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "doc.text")
                    .font(.system(size: 10.5))
                Text(name)
                    .font(.code(11))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .buttonStyle(LinkButtonStyle(fontSize: 11, tint: Theme.ink2, hoverTint: Theme.ink))
        .disabled(path == nil)
        .help(path.map { "Open \($0)" } ?? "")
    }
}

// MARK: - meters

/// Frame-rate meter smoothing lives outside SwiftUI state: TimelineView
/// drives redraws, this object just advances the physics on demand.
final class MeterEngine {
    private var mic = SmoothedMeter()
    private var system = SmoothedMeter()

    func sample(micDb: Double, systemDb: Double, at date: Date) -> (mic: SmoothedMeter, system: SmoothedMeter) {
        mic.step(targetDb: micDb, now: date)
        system.step(targetDb: systemDb, now: date)
        return (mic, system)
    }
}

/// Per-source levels with their readings, for checking that both sources
/// are actually arriving.
struct LevelMeters: View {
    let snapshot: ControlSnapshot
    @State private var engine = MeterEngine()

    var body: some View {
        let micDb = snapshot.paused ? -120 : snapshot.peakMicDb
        let systemDb = snapshot.paused ? -120 : snapshot.peakSystemDb
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: snapshot.paused)) { context in
            let levels = engine.sample(micDb: micDb, systemDb: systemDb, at: context.date)
            VStack(spacing: 10) {
                MeterRow(label: "Microphone", db: micDb, meter: levels.mic)
                MeterRow(label: "Mac audio", db: systemDb, meter: levels.system)
            }
        }
    }
}

struct MeterRow: View {
    let label: String
    let db: Double
    let meter: SmoothedMeter

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.ui(12.5))
                    .foregroundStyle(Theme.ink2)
                Spacer()
                Text(db <= -119 ? "—" : String(format: "%.0f dB", db))
                    .font(.figures(11.5))
                    .foregroundStyle(Theme.ink3)
            }
            MeterBar(level: meter.level, peak: meter.peak, hot: MeterScale.zone(db: db) == .hot)
                .frame(height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(db <= -119 ? "Silent" : String(format: "%.0f decibels", db))
    }
}

/// A hairline gauge: ink while the level is healthy, the warning colour when
/// it is about to clip.
struct MeterBar: View {
    let level: Double // 0…1
    let peak: Double // 0…1
    var hot = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.well)
                Capsule()
                    .fill(hot ? Theme.warn : Theme.ink2)
                    .frame(width: max(0, geo.size.width * level))
                if peak > 0.01 {
                    Capsule()
                        .fill(Theme.ink)
                        .frame(width: 2)
                        .offset(x: max(0, geo.size.width * peak - 2))
                }
            }
        }
    }
}

// MARK: - events

struct EventRow: View {
    let event: SessionEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(timeText)
                .font(.figures(11))
                .foregroundStyle(Theme.ink3)
            Text(SessionEventWords.plain(event.message))
                .font(.ui(11.5))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        // The engine's own words, file names included.
        .help(event.message)
    }

    private var timeText: String {
        guard let ts = event.ts else { return "--:--" }
        return ts.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    private var color: Color {
        switch event.severity {
        case .info: return Theme.ink2
        case .warn: return Theme.warn
        case .error: return Theme.err
        }
    }
}

// MARK: - render hooks

private struct NowPreviewShowsDetailsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The offscreen renderer cannot open an inspector; this draws it beside
    /// the stage instead.
    var nowPreviewShowsDetails: Bool {
        get { self[NowPreviewShowsDetailsKey.self] }
        set { self[NowPreviewShowsDetailsKey.self] = newValue }
    }
}
