// Parsers for huske's on-disk transcript contract
// (specs/001-huske-recorder/contracts/transcript-format.md):
//   <output_root>/YYYY-MM-DD/HHMMSS_<sessionid8>_<seq>.md
// with YAML frontmatter and a body of `[HH:MM:SS · source]` runs.
//
// The frontmatter is a fixed, flat key/value block (plus one list key), so a
// contract-shaped parser beats a YAML dependency: zero third-party code, and
// it cannot be silently lenient about the contract.

import Foundation

public struct TranscriptMeta: Equatable, Sendable {
    public var sessionId: String = ""
    public var chunkSeq: Int = 0
    public var date: String = ""
    public var startTime: Date?
    public var endTime: Date?
    public var rawStartTime: String = ""
    public var durationSeconds: Int = 0
    public var durationActualSeconds: Double = 0
    public var gapSeconds: Double = 0
    public var audioSources: [String] = []
    public var model: String = ""
    public var language: String = ""
    public var incomplete: Bool = false
    public var huskeVersion: String = ""
    /// Additive keys the contract allows (`origin`, `device`, `title`,
    /// `import_id` on imported recordings, …), scalar values only.
    public var extra: [String: String] = [:]
    /// `meeting_attendees`: who was invited to the calendar meeting this
    /// transcript belongs to (ADR 0016), when the engine was told to name them.
    public var meetingAttendees: [String] = []

    public init() {}

    /// The calendar meeting this transcript belongs to (ADR 0016).
    public var meetingTitle: String? {
        extra["meeting_title"].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `<provider>:<model>` when a language model cleaned this transcript up
    /// (`apple:apple-on-device`, `anthropic:claude-haiku-5-5`).
    public var postprocessedBy: String? {
        extra["postprocessed_by"].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// File name of the untouched ASR output kept beside a cleaned-up
    /// transcript (`<name>.asr.txt`, same format as the transcript).
    public var rawTranscript: String? {
        extra["raw_transcript"].flatMap { $0.isEmpty ? nil : $0 }
    }
}

public struct TranscriptRun: Equatable, Sendable, Identifiable {
    public enum Source: String, Sendable {
        case mic
        case system
        case micEcho = "mic · echo"
        case unknown
    }

    public let index: Int
    public let time: String // "HH:MM:SS" head timestamp of the run
    public let source: Source
    public let text: String
    /// Who said a system run, when the call app showed it:
    /// `[09:30:00 · system · Ana Ruiz]` (ADR 0015).
    public let speaker: String?

    public var id: Int { index }

    public init(index: Int, time: String, source: Source, text: String, speaker: String? = nil) {
        self.index = index
        self.time = time
        self.source = source
        self.text = text
        self.speaker = speaker
    }
}

public struct TranscriptDocument: Equatable, Sendable {
    public let meta: TranscriptMeta
    public let heading: String?
    public let runs: [TranscriptRun]
    public let rawBody: String
    /// True when the body is the legacy literal no-speech marker.
    public var isEmpty: Bool {
        guard runs.isEmpty else { return false }
        let content = rawBody.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("# ") }
        return content == ["_(no speech detected)_"]
    }
}

public struct TranscriptFilenameInfo: Equatable, Sendable {
    public let timeString: String // "HH:MM:SS"
    public let sessionId8: String
    public let chunkSeq: Int
}

public enum TranscriptParser {
    // MARK: filename

    /// `091500_8a3f2c19_002.md` → time/session/seq. Tolerates the collision
    /// disambiguation suffix (`..._002_a1b2.md`).
    public static func parseFilename(_ name: String) -> TranscriptFilenameInfo? {
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        let parts = stem.split(separator: "_")
        guard parts.count >= 3 else { return nil }
        let hhmmss = parts[0]
        let sid = parts[1]
        let seq = parts[2]
        guard hhmmss.count == 6, hhmmss.allSatisfy(\.isNumber),
              sid.count == 8,
              let seqInt = Int(seq)
        else { return nil }
        let h = hhmmss.prefix(2)
        let m = hhmmss.dropFirst(2).prefix(2)
        let s = hhmmss.dropFirst(4).prefix(2)
        return TranscriptFilenameInfo(
            timeString: "\(h):\(m):\(s)",
            sessionId8: String(sid),
            chunkSeq: seqInt
        )
    }

    /// True for day folders like `2026-05-07`.
    public static func isDayFolder(_ name: String) -> Bool {
        let parts = name.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2
        else { return false }
        return parts.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    /// Where the raw sibling named by `raw_transcript` lives: next to the
    /// transcript, and only there. The name comes from a file anyone can
    /// edit, so anything that is not a plain file name — a path separator,
    /// `.`/`..`, a hidden name, the transcript itself — resolves to nothing.
    public static func rawSiblingURL(for transcript: URL, rawName: String) -> URL? {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty,
              !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              !name.hasPrefix("."), !name.hasPrefix("~"),
              name != transcript.lastPathComponent
        else { return nil }
        return transcript.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
    }

    // MARK: full document

    public static func parse(_ text: String) -> TranscriptDocument? {
        guard let (frontmatter, body) = splitFrontmatter(text) else { return nil }
        let meta = parseFrontmatter(frontmatter)
        let (heading, runs) = parseBody(body)
        return TranscriptDocument(meta: meta, heading: heading, runs: runs, rawBody: body)
    }

    static func splitFrontmatter(_ text: String) -> (String, String)? {
        guard text.hasPrefix("---") else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        for (i, line) in lines.enumerated().dropFirst() {
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                let front = lines[1..<i].joined(separator: "\n")
                let body = lines[(i + 1)...].joined(separator: "\n")
                return (front, body)
            }
        }
        return nil
    }

    static func parseFrontmatter(_ front: String) -> TranscriptMeta {
        var meta = TranscriptMeta()
        var pendingListKey: String?
        for rawLine in front.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("- "), let key = pendingListKey {
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if key == "audio_sources" { meta.audioSources.append(unquote(item)) }
                if key == "meeting_attendees" { meta.meetingAttendees.append(unquote(item)) }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.isEmpty {
                pendingListKey = key
                continue
            }
            pendingListKey = nil
            apply(key: key, value: unquote(value), to: &meta)
        }
        return meta
    }

    private static func apply(key: String, value: String, to meta: inout TranscriptMeta) {
        switch key {
        case "session_id": meta.sessionId = value
        case "chunk_seq": meta.chunkSeq = Int(value) ?? 0
        case "date": meta.date = value
        case "start_time":
            meta.rawStartTime = value
            meta.startTime = ISO8601.parse(value)
        case "end_time": meta.endTime = ISO8601.parse(value)
        case "duration_seconds": meta.durationSeconds = Int(Double(value) ?? 0)
        case "duration_actual_seconds": meta.durationActualSeconds = Double(value) ?? 0
        case "gap_seconds": meta.gapSeconds = Double(value) ?? 0
        case "audio_sources":
            // Inline form: [microphone, system]
            if value.hasPrefix("["), value.hasSuffix("]") {
                meta.audioSources = value.dropFirst().dropLast()
                    .split(separator: ",")
                    .map { unquote($0.trimmingCharacters(in: .whitespaces)) }
                    .filter { !$0.isEmpty }
            }
        case "model": meta.model = value
        case "language": meta.language = value
        case "incomplete": meta.incomplete = (value == "true")
        case "huske_version": meta.huskeVersion = value
        default: meta.extra[key] = value
        }
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if value.hasPrefix("'") && value.hasSuffix("'") {
            // YAML single quotes escape a quote by doubling it: 'O''Neil'.
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if value.hasPrefix("\"") && value.hasSuffix("\"") {
            return String(value.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return value
    }

    // MARK: body

    /// Body paragraphs look like `[09:30:00 · system] Olá, vamos começar.`
    /// Runs may wrap over multiple lines until the next `[` paragraph head or
    /// a blank line followed by a new head.
    static func parseBody(_ body: String) -> (heading: String?, runs: [TranscriptRun]) {
        var heading: String?
        var runs: [TranscriptRun] = []
        var currentHead: (time: String, source: TranscriptRun.Source, speaker: String?)?
        var currentText: [String] = []

        func flush() {
            if let head = currentHead {
                let text = currentText.joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    runs.append(
                        TranscriptRun(
                            index: runs.count, time: head.time, source: head.source, text: text,
                            speaker: head.speaker))
                }
            }
            currentHead = nil
            currentText = []
        }

        for rawLine in body.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# "), heading == nil, currentHead == nil {
                heading = String(line.dropFirst(2))
                continue
            }
            if let (time, source, rest, speaker) = parseRunHead(line) {
                flush()
                currentHead = (time, source, speaker)
                currentText = rest.isEmpty ? [] : [rest]
                continue
            }
            if line.isEmpty { continue }
            if currentHead != nil {
                currentText.append(line)
            }
        }
        flush()
        return (heading, runs)
    }

    /// `[09:30:00 · system] text` → ("09:30:00", .system, "text", nil);
    /// `[09:30:00 · system · Ana Ruiz] text` → ("09:30:00", .system, "text", "Ana Ruiz").
    static func parseRunHead(_ line: String) -> (String, TranscriptRun.Source, String, String?)? {
        guard line.hasPrefix("["),
              let close = line.firstIndex(of: "]")
        else { return nil }
        let inside = line[line.index(after: line.startIndex)..<close]
        let parts = inside.components(separatedBy: " · ")
        guard let time = parts.first,
              time.count == 8,
              parts.count >= 2
        else { return nil }
        let sourceRaw = parts.dropFirst().joined(separator: " · ")
        var source: TranscriptRun.Source
        var speaker: String?
        switch sourceRaw {
        case "mic": source = .mic
        case "system": source = .system
        case "mic · echo": source = .micEcho
        default: source = .unknown
        }
        // a system run the call app named: "system · Ana Ruiz"
        if source == .unknown, parts.count >= 3, parts[1] == "system" {
            let name = parts.dropFirst(2).joined(separator: " · ").trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                source = .system
                speaker = name
            }
        }
        let rest = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        return (String(time), source, rest, speaker)
    }
}
