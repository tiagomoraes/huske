// Finds the video-call link in a calendar event. Calendars put it in different
// places — Zoom in the location, Google Meet in the notes ("Join with Google
// Meet: https://meet.google.com/…"), Teams in the notes inside <angle
// brackets> — so the event's URL, location and notes are searched in that
// order, and the first call link wins. Links to documents, agendas or
// anything else are not call links.

import Foundation

public enum MeetingLink {
    /// Hosts that start a call. A subdomain counts (`company.zoom.us`).
    static let hosts: [String] = [
        "zoom.us",
        "zoomgov.com",
        "meet.google.com",
        "teams.microsoft.com",
        "teams.live.com",
        "webex.com",
        "whereby.com",
        "facetime.apple.com",
        "meet.jit.si",
        "gotomeeting.com",
        "meet.goto.com",
        "around.co",
        "discord.gg",
        "chime.aws",
        "app.slack.com",
    ]

    private static let pattern: NSRegularExpression = {
        let alternatives = hosts
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        // Scheme, optional subdomains, a known host, then a path up to
        // whitespace or a closing delimiter.
        let regex = #"https?://(?:[a-z0-9-]+\.)*(?:"# + alternatives + #")(?::\d+)?(?:/[^\s<>"'\])]*)?"#
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: regex, options: [.caseInsensitive])
    }()

    /// Characters that end a sentence rather than a link.
    private static let trailing = CharacterSet(charactersIn: ".,;:!?*")

    /// The first `https` call link in `text`, if any.
    public static func find(in text: String?) -> URL? {
        guard let text, !text.isEmpty else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: range) {
            guard let found = Range(match.range, in: text) else { continue }
            var candidate = String(text[found])
            while let last = candidate.unicodeScalars.last, trailing.contains(last) {
                candidate.unicodeScalars.removeLast()
            }
            guard candidate.lowercased().hasPrefix("https://"),
                  let url = URL(string: candidate),
                  let host = url.host?.lowercased(),
                  isCallHost(host, path: url.path)
            else { continue }
            return url
        }
        return nil
    }

    /// The first call link across an event's fields, in priority order.
    public static func find(inAny fields: [String?]) -> URL? {
        for field in fields {
            if let url = find(in: field) { return url }
        }
        return nil
    }

    static func isCallHost(_ host: String, path: String) -> Bool {
        for known in hosts where host == known || host.hasSuffix("." + known) {
            // Slack is a call only as a huddle link, not any workspace URL.
            if known == "app.slack.com" { return path.lowercased().hasPrefix("/huddle") }
            return true
        }
        return false
    }
}
