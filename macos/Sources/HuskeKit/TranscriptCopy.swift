import Foundation

/// A conversation as plain text, for the pasteboard (Copy Transcript, ⌘C on
/// a selected conversation): one paragraph per run, led by who said it.
public enum TranscriptCopy {
    /// "Ana: Shall we start?\n\nYou: Yes." Runs with no known speaker are
    /// the bare text.
    public static func plainText(_ runs: [TranscriptRun]) -> String {
        runs.map { run in
            let who = speakerLabel(run)
            return who.isEmpty ? run.text : "\(who): \(run.text)"
        }
        .joined(separator: "\n\n")
    }

    /// The name the call app showed; "You" for the microphone; "Remote" for
    /// the Mac's audio without a name; "Echo" for a line the speakers played
    /// back into the mic.
    public static func speakerLabel(_ run: TranscriptRun) -> String {
        if let speaker = run.speaker { return speaker }
        switch run.source {
        case .mic: return "You"
        case .system: return "Remote"
        case .micEcho: return "Echo"
        case .unknown: return ""
        }
    }
}
