// The calendar snapshot the engine reads to name the meeting in each
// transcript (specs/003-calendar/contracts/calendar-snapshot.md). Only what
// naming needs leaves EventKit: titles, times, attendee *names* and whether
// there was a call link — never e-mail addresses, links, notes or locations.

import Foundation

public enum CalendarSnapshot {
    public static let version = 1
    /// The past week (a phone recording can sync days later) and the next two
    /// days.
    public static let lookBack: TimeInterval = 7 * 86_400
    public static let lookAhead: TimeInterval = 2 * 86_400
    static let maxAttendees = 50

    public static func window(around now: Date) -> (start: Date, end: Date) {
        (now.addingTimeInterval(-lookBack), now.addingTimeInterval(lookAhead))
    }

    /// The snapshot document for `meetings` (MeetingAgenda.snapshotMeetings).
    public static func encode(
        meetings: [MeetingEvent], windowStart: Date, windowEnd: Date, generatedAt: Date
    ) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = TimeZone(identifier: "UTC")
        let events: [[String: Any]] = meetings
            .filter { $0.end > $0.start && !$0.isAllDay && !$0.declined }
            .map { meeting in
                var names: [String] = []
                for attendee in meeting.attendees {
                    guard let name = attendee.displayName, !names.contains(name) else { continue }
                    names.append(name)
                    if names.count == maxAttendees { break }
                }
                return [
                    "id": meeting.id,
                    "title": meeting.displayTitle,
                    "start": iso.string(from: meeting.start),
                    "end": iso.string(from: meeting.end),
                    "attendees": names,
                    "has_call_link": meeting.hasCallLink,
                ]
            }
        let document: [String: Any] = [
            "version": version,
            "generated_at": iso.string(from: generatedAt),
            "window_start": iso.string(from: windowStart),
            "window_end": iso.string(from: windowEnd),
            "events": events,
        ]
        return try JSONSerialization.data(
            withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
    }

    /// Writes `data` atomically, readable by this user only (file 0600, a new
    /// folder 0700).
    public static func write(_ data: Data, to url: URL, fileManager: FileManager = .default) throws {
        let folder = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: folder.path) {
            try fileManager.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        let temp = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fileManager.createFile(
            atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600])
        else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path])
        }
        do {
            if rename(temp.path, url.path) != 0 {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        } catch {
            try? fileManager.removeItem(at: temp)
            throw error
        }
    }

    /// Removes the snapshot (calendar disconnected); a missing file is fine.
    public static func remove(at url: URL, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: url)
    }
}
