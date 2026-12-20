// The engine's activity lines in the app's words. The engine logs for a
// terminal ("chunk 002 → 093012_8a3f2c19_002.md"); the app calls a chunk a
// piece, as Settings does, and leaves file names to the transcript itself.

import Foundation

public enum SessionEventWords {
    public static func plain(_ message: String) -> String {
        let text = message.trimmingCharacters(in: .whitespaces)
        guard let match = text.firstMatch(of: #/^chunk (\d+)\s+(.*)$/#),
              let number = Int(match.1)
        else { return capitalized(text) }
        let rest = String(match.2)
        let piece = "Piece \(number)"
        if rest == "queued for transcription" { return "\(piece) is waiting to be transcribed" }
        if rest.hasPrefix("→ ") || rest.hasPrefix("-> ") { return "\(piece) transcribed" }
        if rest == "produced no transcript path" { return "\(piece) produced no transcript" }
        return "\(piece) \(rest)"
    }

    static func capitalized(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
