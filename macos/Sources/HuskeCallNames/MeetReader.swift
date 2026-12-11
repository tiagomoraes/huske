// Google Meet in a Chromium browser (Chrome, Arc, Brave, Edge, ...).
//
// Meet marks nobody as talking in words. Each tile shows the person's name as
// text, and the talking tile gets a CSS class, which the browser's tree
// carries (AXDOMClassList). That class is a build name Google changes between
// releases: as of October 2026 it is "v5h6Xc" (Yogurt, measured: it sits on
// exactly one tile and moves to whoever talks). When it is gone, nobody is
// marked, and only a call of two can be named. A tile is the element seven
// levels above a name's text, holding just that one name.

import Foundation

enum MeetReader {
    static let talkingClasses: Set<String> = ["v5h6Xc"]
    static let tileUp = 7

    /// Text in Meet's window that is never a person: times, the meeting code, chat.
    static let notAName = Pattern(
        #"^\d{1,2}[:.]\d{2}(\s?[AP]M)?$|^[a-z]{3}-[a-z]{4}-[a-z]{3}$|says in chat|^(AM|PM)$|^\d+$"#,
        ignoreCase: true)
    static let notANameChars = Pattern(#"\d|[?!…:/⌘<>@#={}]|\.\.|\s[-–—|]\s"#)
    /// "(presenting)", "(You)" after a tile's name; Portuguese too.
    static let suffix = Pattern(
        #"\s*\((presenting|presentation|you|você|voce|apresentando|apresentação)[^)]*\)\s*$"#,
        ignoreCase: true)
    static let youSuffix = Pattern(#"\((you|você|voce)\)\s*$"#, ignoreCase: true)
    static let selfWords: Set<String> = ["you", "você", "voce"]

    /// Meet's own words that stand alone like a name. The People panel's section
    /// headings are written in capitals ("IN THE MEETING"), so every word starts
    /// with one; any case of these is never a person.
    static let meetWords: Set<String> = [
        "meet", "reframe", "captions", "chat", "people", "activities", "host controls", "present",
        "raise hand", "reactions", "recaptcha", "upgrade", "in the meeting", "contributors",
        "waiting to join", "raised hands", "hands raised", "viewers", "meeting host", "host",
        "co-host", "admit", "deny",
        // Portuguese (Brazil)
        "pessoas", "atividades", "legendas", "apresentar", "reações", "na reunião", "colaboradores",
        "aguardando para participar", "mãos levantadas", "organizador", "organizador da reunião",
        "coorganizador", "admitir", "recusar", "convidados", "controles do organizador",
    ]
    /// The chat panel: its messages stand alone like names.
    static let chat = Pattern(#"\b(chat|messages?|mensagens?)\b"#, ignoreCase: true)
    /// The window and the page carry the meeting's name ("Weekly chat"): only
    /// what's inside them is checked for the chat panel.
    static let page: Set<String> = ["AXWindow", "AXWebArea", "frame", "document web", "window"]
    /// A toast, banner or other live area: Meet's messages, never a tile.
    static let live: Set<String> = [
        "alert", "notification", "status bar", "status", "log", "marquee", "timer", "AXApplicationAlert",
        "AXApplicationStatus", "AXApplicationLog", "AXApplicationTimer", "AXApplicationMarquee",
    ]
    static let meetTitle = Pattern(#"\bMeet\b"#)
    /// The window title's parts: "Meet: Weekly sync - Camera and microphone
    /// recording - Google Chrome - Alex (Work)". Each part is the page's own
    /// words (the meeting's name, the browser's) and never a person.
    static let titleSplit = Pattern(#"\s+[-–—|]\s+|^Meet:\s+"#)

    static func isLive(_ n: AXNode) -> Bool {
        live.contains(n.r) || (n.s.map { live.contains($0) } ?? false)
    }

    /// A tile's name, or nil for anything else Meet writes in a box of its own:
    /// toasts and lobby sentences, times, a shared tab's title, control labels.
    /// A name has no digits, no sentence ending, at most five words, and in a
    /// name of several words every word starts with a capital (or is a particle,
    /// or comes from a script without capitals).
    static func name(_ text: String) -> String? {
        let name = trimmed(suffix.replace(nfkc(text), with: ""))
        guard name.count >= 2, name.count <= 60, hasLetter.test(name), !notAName.test(name) else { return nil }
        if notANameChars.test(name) || meetWords.contains(low(name)) { return nil }
        let ws = words(name)
        // "Jr." and initials end with a period; a sentence does too
        if name.hasSuffix("."), let last = ws.last, last.dropLast().count > 2 { return nil }
        if ws.count > 5 { return nil }
        if ws.count > 1, ws.contains(where: { startsLowercase.test($0) && !particles.contains($0) }) { return nil }
        return name
    }

    static func read(_ windows: [AXWindow], talkingClasses marks: Set<String> = talkingClasses) -> CallReading {
        var order: [ObjectIdentifier] = []
        var groups: [ObjectIdentifier: (root: AXNode, names: [String])] = [:]
        /// names Meet wrote with "(You)" after them: the person's own tile or People row
        var mine = Set<String>()
        for w in windows {
            if let title = w.title, !meetTitle.test(title) { continue }
            let skip = Set(titleSplit.split(w.title ?? "").map(low))
            walk(w.tree) { n, up in
                guard staticText.contains(n.r), up.count >= tileUp else { return }
                if up.contains(where: isLive) { return }
                if up.contains(where: { !page.contains($0.r) && chat.test($0.d ?? $0.t ?? "") }) { return }
                guard let text = n.v ?? n.t, let name = name(text), !skip.contains(low(name)) else { return }
                if youSuffix.test(text) { mine.insert(low(name)) }
                let root = up[up.count - tileUp]
                let key = ObjectIdentifier(root)
                if groups[key] == nil {
                    order.append(key)
                    groups[key] = (root, [])
                }
                groups[key]!.names.append(name)
            }
        }
        var speaking: [String] = [], participants: [String] = []
        var me: String?
        for key in order {
            guard let (root, names) = groups[key] else { continue }
            let one = uniq(names)
            guard one.count == 1 else { continue }
            participants.append(one[0])
            // Meet labels the person's own tile "You", or their name with "(You)" after it
            if selfWords.contains(low(one[0])) || mine.contains(low(one[0])) { me = one[0] }
            if anyNode(root, { $0.c?.contains(where: marks.contains) ?? false }) { speaking.append(one[0]) }
        }
        return CallReading(speaking: uniq(speaking), participants: uniq(participants), me: me)
    }
}
