// What a call app's window says about who is in the call and who is talking
// (ADR 0015). `huske-callwatch` copies the window's accessibility tree into
// `AXNode`s and these readers turn it into a `CallReading`; the engine
// (huske/callnames) decides which transcript lines get which name.
//
// The Meet and Teams readers are a port of Yogurt's call names (MIT,
// https://github.com/frigadehq/yogurt, app/src/main/callNames/parse.ts),
// measured by its authors on real calls. Every rule fails towards reading
// nothing: a changed app means plain `system` lines, never a wrong name.

import Foundation

/// One element of an app's accessibility tree, as the helper copies it: role,
/// subrole, description, title, value, identifier, DOM classes, children. The
/// JSON keys match Yogurt's helper, so trees captured by either read the same.
public final class AXNode: Codable, Sendable {
    public let r: String
    public let s: String?
    public let d: String?
    public let t: String?
    public let v: String?
    public let i: String?
    public let c: [String]?
    public let k: [AXNode]?

    public init(
        r: String, s: String? = nil, d: String? = nil, t: String? = nil, v: String? = nil,
        i: String? = nil, c: [String]? = nil, k: [AXNode]? = nil
    ) {
        self.r = r
        self.s = s
        self.d = d
        self.t = t
        self.v = v
        self.i = i
        self.c = c
        self.k = k
    }

    /// The words an element carries: description, title, value.
    var texts: [String] { [d, t, v].compactMap { $0 }.filter { !$0.isEmpty } }

    /// Whether one of its DOM classes is `family` + `_` + a build hash
    /// (`speaking_ieJ4Sq`, `tile__4e9aa`): the family survives a rebuild.
    func hasClass(family: String) -> Bool {
        guard let c else { return false }
        let prefix = family + "_"
        return c.contains { $0.hasPrefix(prefix) && $0.count > prefix.count }
    }
}

/// A call window: its title (a browser's front tab) and tree.
public struct AXWindow: Codable, Sendable {
    public let title: String?
    public let id: String?
    public let tree: AXNode

    public init(title: String? = nil, id: String? = nil, tree: AXNode) {
        self.title = title
        self.id = id
        self.tree = tree
    }
}

/// The call apps that can be read.
public enum CallKind: String, Codable, Sendable, CaseIterable {
    case meet, teams, discord
}

/// What the call app shows right now.
public struct CallReading: Equatable, Sendable {
    /// Who the app marks as talking.
    public var speaking: [String]
    /// Everyone the app shows in the call, the person using Huske too.
    public var participants: [String]
    /// The person using Huske, when the app says which one they are.
    public var me: String?
    /// `speaking` is only the one other person not muted (Teams meetings mark
    /// nobody), not a mark of the app: trusted only while the whole call is in view.
    public var byMute: Bool

    public init(speaking: [String] = [], participants: [String] = [], me: String? = nil, byMute: Bool = false) {
        self.speaking = speaking
        self.participants = participants
        self.me = me
        self.byMute = byMute
    }
}

/// What the call app shows right now, read by the reader for its kind.
public func readCall(_ kind: CallKind, windows: [AXWindow], myNames: [String] = []) -> CallReading {
    var reading: CallReading
    switch kind {
    case .meet: reading = MeetReader.read(windows)
    case .teams: reading = TeamsReader.read(windows, myNames: myNames)
    case .discord: reading = DiscordReader.read(windows, myNames: myNames)
    }
    // The app didn't say which one is the person using Huske (Meet marks it
    // only in its People panel): the one shown under their own name is.
    if reading.me == nil {
        let mine = Set(myNames.map(low).filter { !$0.isEmpty })
        let matches = reading.participants.filter { mine.contains(low($0)) }
        if matches.count == 1 { reading.me = matches[0] }
    }
    return reading
}

// MARK: - Shared helpers

/// An ICU regular expression, compiled once. `NSRegularExpression` is
/// immutable and safe to share across threads.
struct Pattern: @unchecked Sendable {
    let re: NSRegularExpression

    init(_ pattern: String, ignoreCase: Bool = false) {
        // A bad pattern is a programming error caught by the tests.
        re = try! NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
    }

    private func range(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }

    func test(_ s: String) -> Bool { re.firstMatch(in: s, range: range(s)) != nil }

    /// The groups of the first match (index 0 is the whole match), or nil.
    func match(_ s: String) -> [String?]? {
        guard let m = re.firstMatch(in: s, range: range(s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            guard r.location != NSNotFound, let rr = Range(r, in: s) else { return nil }
            return String(s[rr])
        }
    }

    /// The whole first match and where it starts, or nil.
    func first(_ s: String) -> (text: String, start: String.Index)? {
        guard let m = re.firstMatch(in: s, range: range(s)), let rr = Range(m.range, in: s) else { return nil }
        return (String(s[rr]), rr.lowerBound)
    }

    func replace(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: range(s), withTemplate: template)
    }

    func split(_ s: String) -> [String] {
        var out: [String] = []
        var last = s.startIndex
        for m in re.matches(in: s, range: range(s)) {
            guard let rr = Range(m.range, in: s) else { continue }
            out.append(String(s[last..<rr.lowerBound]))
            last = rr.upperBound
        }
        out.append(String(s[last...]))
        return out
    }
}

/// Compatibility-normalised (NFKC), as JavaScript's `normalize('NFKC')`.
func nfkc(_ s: String) -> String { s.precomposedStringWithCompatibilityMapping }

/// For comparing: NFKC, lower case, trimmed.
func low(_ s: String) -> String { nfkc(s).lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }

func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

/// Each one once (compared in lower case), the last written form kept, in
/// first-seen order — as Yogurt's `uniq`.
func uniq(_ xs: [String]) -> [String] {
    var order: [String] = []
    var form: [String: String] = [:]
    for x in xs {
        let key = x.lowercased()
        if form[key] == nil { order.append(key) }
        form[key] = x
    }
    return order.compactMap { form[$0] }
}

/// Every element under `root` (itself first) with its ancestors, root first.
func walk(_ root: AXNode, _ visit: (AXNode, [AXNode]) -> Void) {
    var path: [AXNode] = []
    func go(_ n: AXNode) {
        visit(n, path)
        guard let kids = n.k, !kids.isEmpty else { return }
        path.append(n)
        for k in kids { go(k) }
        path.removeLast()
    }
    go(root)
}

/// Whether any element under `root` (itself included) satisfies `test`.
func anyNode(_ root: AXNode, _ test: (AXNode) -> Bool) -> Bool {
    if test(root) { return true }
    for k in root.k ?? [] where anyNode(k, test) { return true }
    return false
}

/// A role has two names in Yogurt's trees: macOS Accessibility's and AT-SPI's
/// (Linux). Huske reads only macOS, but keeping both lets the readers run on
/// trees captured by Yogurt's helper too.
let staticText: Set<String> = ["AXStaticText", "static", "label", "text", "paragraph", "heading", "caption"]

/// Lowercase words that sit inside real names: Ana María de la Cruz.
let particles: Set<String> = [
    "de", "del", "della", "der", "den", "di", "da", "das", "do", "dos", "du", "la", "le", "van", "von",
    "ter", "ten", "y", "e", "bin", "binti", "al", "el", "ibn", "zu",
]

let hasLetter = Pattern(#"\p{L}"#)
let startsLowercase = Pattern(#"^\p{Ll}"#)
let whitespace = Pattern(#"\s+"#)

func words(_ s: String) -> [String] { whitespace.split(trimmed(s)).filter { !$0.isEmpty } }
