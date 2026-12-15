// huske-callwatch: who is in a call and who is talking, as the call app shows
// it (ADR 0015). The engine runs `huske-callwatch watch` while it records
// system audio and reads one JSON line per reading from stdout; closing stdin
// ends the watch.
//
//   huske-callwatch watch [--every MS] [--me NAME]...
//   huske-callwatch status [--prompt]     {"trusted": true, "supported": true, "responsible": {...}}
//   huske-callwatch dump --kind meet|teams|discord     the call windows' trees, as JSON
//   huske-callwatch parse --kind KIND [--me NAME]...   a reading of trees given on stdin
//
// Lines `watch` writes, one JSON object each:
//   {"t": ms, "kind": "meet", "speaking": [...], "participants": [...], "me": "...", "byMute": true}
//   {"t": ms, "kind": "teams", "error": "no-names"}      a call window nobody could be read from
//   {"t": ms, "status": "idle" | "no-call-window" | "not-trusted" | "unsupported", "kind": ...}
//     "not-trusted" also carries "responsible": {"name", "path", "bundleID"}, the app
//     macOS asks about Accessibility for this helper (see ResponsibleApp)
//
// Nothing is clicked or changed in the call app, nothing is written to disk,
// and no audio is touched: Core Audio says only which apps hold the mic.

import AppKit
import ApplicationServices
import HuskeCallNames

let version = "1"

func writeLine(_ v: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]) else { return }
    FileHandle.standardOutput.write(d)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("huske-callwatch: \(message)\n".utf8))
    exit(2)
}

func nowMS() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

/// The person's own names: the ones given, and the Mac account's full name.
func myNames(_ given: [String]) -> [String] {
    var out = given.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    let full = NSFullUserName()
    if !full.isEmpty, !out.contains(where: { $0.lowercased() == full.lowercased() }) { out.append(full) }
    return out
}

// MARK: - Arguments

struct Options {
    var command = ""
    var every = 400
    var me: [String] = []
    var kind: CallKind?
    var prompt = false
}

func parseOptions(_ argv: [String]) -> Options {
    var o = Options()
    var it = argv.dropFirst().makeIterator()
    guard let command = it.next() else { fail("usage: huske-callwatch watch|status|dump|parse") }
    if command == "--version" {
        print(version)
        exit(0)
    }
    o.command = command
    while let arg = it.next() {
        switch arg {
        case "--every":
            guard let v = it.next(), let n = Int(v), n >= 100 else { fail("--every takes milliseconds (100 or more)") }
            o.every = n
        case "--me":
            guard let v = it.next() else { fail("--me takes a name") }
            o.me.append(v)
        case "--kind":
            guard let v = it.next(), let k = CallKind(rawValue: v) else { fail("--kind takes meet, teams or discord") }
            o.kind = k
        case "--prompt":
            o.prompt = true
        case "--version":
            print(version)
            exit(0)
        default:
            fail("unknown argument \(arg)")
        }
    }
    return o
}

// MARK: - Watching

/// How long an app that was in a call stays watched after it lets go of the
/// microphone: muted in Discord, or a browser that pauses capture.
let keepAfterCall: TimeInterval = 90
/// How often to look while no call app holds the mic.
let idleEvery: TimeInterval = 1.5

@MainActor
final class Watch {
    let every: TimeInterval
    let names: [String]
    let asker = TreeAsker()
    /// The status last written, so each change is written once.
    private var status: String?
    private var statusKind: String?
    /// When each app (by pid) last showed a call.
    private var inCall: [pid_t: (app: CallApp, at: Date)] = [:]
    /// The app macOS asks about Accessibility for this helper. It never
    /// changes while the helper runs.
    private lazy var responsible = ResponsibleApp.current()

    init(every: Int, names: [String]) {
        self.every = TimeInterval(every) / 1000
        self.names = names
    }

    private func setStatus(_ s: String, _ kind: CallKind?) {
        guard s != status || kind?.rawValue != statusKind else { return }
        status = s
        statusKind = kind?.rawValue
        var line: [String: Any] = ["t": nowMS(), "status": s]
        if let kind { line["kind"] = kind.rawValue }
        // who to allow: Huske, the Terminal that ran `huske run`, or the other
        // copy of Huske that started the engine
        if s == "not-trusted", let responsible { line["responsible"] = responsible.json }
        writeLine(line)
    }

    /// The call apps to look at, the frontmost first: those holding the mic,
    /// and those that showed a call a moment ago and still run.
    private func candidates() -> [(app: CallApp, pid: pid_t)] {
        var out: [(app: CallApp, pid: pid_t)] = []
        func add(_ app: CallApp, _ pid: pid_t) {
            // a helper's pid stands for its app's main process
            let main = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?
                .processIdentifier ?? pid
            if !out.contains(where: { $0.pid == main }) { out.append((app, main)) }
        }
        if #available(macOS 14.2, *) {
            for use in callAppAudio() where use.input { add(use.app, use.pid) }
        }
        let now = Date()
        for (pid, seen) in inCall {
            let alive = NSRunningApplication(processIdentifier: pid) != nil
            if alive, now.timeIntervalSince(seen.at) < keepAfterCall {
                add(seen.app, pid)
            } else {
                inCall[pid] = nil
                asker.reset(pid)
            }
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return out.sorted { a, _ in a.pid == front }
    }

    /// One look: a reading line, or a status when there is no call to read.
    func tick() -> Bool {
        guard #available(macOS 14.2, *) else {
            setStatus("unsupported", nil)
            return false
        }
        let apps = candidates()
        guard !apps.isEmpty else {
            setStatus("idle", nil)
            return false
        }
        // asked only once a call app holds the mic, so a person who never
        // allowed it hears about it during a call, not all day
        guard AXIsProcessTrusted() else {
            setStatus("not-trusted", apps[0].app.kind)
            return false
        }
        let t = nowMS()
        let deadline = Date().addingTimeInterval(2)
        for (callApp, pid) in apps {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            if callApp.engine == .electron { asker.ask(app, pid: pid, engine: callApp.engine) }
            let wins = callWindows(app, callApp, asker: asker)
            guard !wins.isEmpty else { continue }
            if callApp.engine == .chromium {
                asker.ask(app, pid: pid, engine: callApp.engine)
                asker.ask(windows: Array(wins.prefix(4)))
            }
            var copier = copier(for: callApp.kind, deadline: deadline)
            let windows = wins.prefix(4).map { w in
                AXWindow(title: axText(axAttr(w, "AXTitle")), tree: copier.copy(w))
            }
            let reading = readCall(callApp.kind, windows: windows, myNames: names)
            if reading.participants.isEmpty && reading.speaking.isEmpty {
                // Discord: no voice channel with the person in it, so no call.
                // Meet and Teams: a call window nobody could be read from.
                if callApp.kind == .discord { continue }
                inCall[pid] = (callApp, Date())
                writeLine(["t": t, "kind": callApp.kind.rawValue, "error": "no-names"])
                status = "in-call"
                return true
            }
            inCall[pid] = (callApp, Date())
            var line: [String: Any] = [
                "t": t, "kind": callApp.kind.rawValue,
                "speaking": reading.speaking, "participants": reading.participants,
            ]
            if let me = reading.me { line["me"] = me }
            if reading.byMute { line["byMute"] = true }
            writeLine(line)
            status = "in-call"
            statusKind = callApp.kind.rawValue
            return true
        }
        setStatus("no-call-window", apps[0].app.kind)
        return false
    }

    func run() -> Never {
        let parent = getppid()
        while true {
            let started = Date()
            let reading = tick()
            if getppid() != parent { finish() }
            let took = Date().timeIntervalSince(started)
            // a slow app (a big page) is read less often, so reading never takes much of the Mac
            let wait = reading ? max(every, took * 2) : max(idleEvery, took * 2)
            // the run loop turns meanwhile: the frontmost app stays current and stdin's end is heard
            RunLoop.current.run(until: Date(timeIntervalSinceNow: wait))
        }
    }

    func finish() -> Never {
        asker.resetAll()
        exit(0)
    }
}

// MARK: - Commands

let options = parseOptions(CommandLine.arguments)

switch options.command {
case "status":
    let trusted =
        options.prompt
        ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        : AXIsProcessTrusted()
    var supported = false
    if #available(macOS 14.2, *) { supported = true }
    var answer: [String: Any] = ["trusted": trusted, "supported": supported, "version": version]
    if let responsible = ResponsibleApp.current() { answer["responsible"] = responsible.json }
    writeLine(answer)

case "watch":
    let watch = Watch(every: options.every, names: myNames(options.me))
    // the engine closes stdin to stop the watch (and a crashed engine closes it too)
    Thread.detachNewThread {
        _ = FileHandle.standardInput.readDataToEndOfFile()
        // Spelled out: `finish()` never returns, and Swift 6.2 (Xcode 26) can't
        // choose between Void and Never for `assumeIsolated`'s result.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { () -> Void in
                watch.finish()
            }
        }
    }
    watch.run()

case "dump":
    // The call windows' trees, for capturing a test fixture by hand. They hold
    // real names: never commit one without replacing them.
    guard let kind = options.kind else { fail("dump needs --kind") }
    guard AXIsProcessTrusted() else { fail("not trusted for Accessibility") }
    let asker = TreeAsker()
    var windows: [AXWindow] = []
    for app in CallApps.all where app.kind == kind {
        for r in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID) {
            let el = AXUIElementCreateApplication(r.processIdentifier)
            AXUIElementSetMessagingTimeout(el, 0.3)
            asker.ask(el, pid: r.processIdentifier, engine: app.engine)
            let wins = callWindows(el, app, asker: asker)
            asker.ask(windows: wins)
            var copier = copier(for: kind, deadline: Date().addingTimeInterval(5))
            windows += wins.prefix(4).map { AXWindow(title: axText(axAttr($0, "AXTitle")), tree: copier.copy($0)) }
        }
    }
    asker.resetAll()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    FileHandle.standardOutput.write((try? encoder.encode(windows)) ?? Data("[]".utf8))
    FileHandle.standardOutput.write(Data("\n".utf8))

case "parse":
    guard let kind = options.kind else { fail("parse needs --kind") }
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard let windows = try? JSONDecoder().decode([AXWindow].self, from: data) else {
        fail("stdin is not a JSON list of windows")
    }
    let r = readCall(kind, windows: windows, myNames: options.me)
    var line: [String: Any] = ["kind": kind.rawValue, "speaking": r.speaking, "participants": r.participants]
    if let me = r.me { line["me"] = me }
    if r.byMute { line["byMute"] = true }
    writeLine(line)

default:
    fail("unknown command \(options.command)")
}
