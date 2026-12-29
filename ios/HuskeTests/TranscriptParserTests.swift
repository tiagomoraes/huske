import XCTest
@testable import Huske

final class TranscriptParserTests: XCTestCase {
    func testHeadingsAndRuns() {
        let markdown = """
        # 09:30 – 09:45 (Wed 2026-05-07)

        [09:30:00 · mic] Olá, vamos começar.

        [09:30:08 · mic · echo] Hoje queria revisar
        o roadmap.
        """
        XCTAssertEqual(TranscriptParser.parse(markdown), [
            .heading("09:30 – 09:45 (Wed 2026-05-07)"),
            .run(time: "09:30:00", source: "mic", text: "Olá, vamos começar."),
            .run(time: "09:30:08", source: "mic · echo", text: "Hoje queria revisar o roadmap."),
        ])
    }

    func testJoinedChunksWithoutBlankLinesStillSplitAtRunHeads() {
        let markdown = "# 10:00 – 10:15 (Thu)\n[10:00:01 · mic] one\n[10:00:09 · mic] two"
        let blocks = TranscriptParser.parse(markdown)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[2], .run(time: "10:00:09", source: "mic", text: "two"))
    }

    func testFrontmatterIsStrippedIfPresent() {
        let markdown = "---\nsession_id: x\nchunk_seq: 1\n---\n\n[10:00:01 · mic] hello"
        XCTAssertEqual(TranscriptParser.parse(markdown), [.run(time: "10:00:01", source: "mic", text: "hello")])
    }

    func testOtherTextIsAParagraph() {
        let blocks = TranscriptParser.parse("_(no speech detected)_\n\n[not a time] words")
        XCTAssertEqual(blocks, [.paragraph("_(no speech detected)_"), .paragraph("[not a time] words")])
    }

    func testDuplicateBlocksGetDistinctIDs() {
        let blocks = TranscriptParser.parse("[10:00:01 · mic] ok\n\n[10:00:01 · mic] ok")
        XCTAssertEqual(blocks.count, 2)
        XCTAssertNotEqual(blocks[0].id, blocks[1].id)
    }

    func testExcerptSkipsHeadingsAndEmptyNotes() {
        XCTAssertEqual(TranscriptParser.excerpt("# 10:00\n\n[10:00:01 · mic] First words."), "First words.")
        XCTAssertNil(TranscriptParser.excerpt("_(no speech detected)_"))
    }
}

final class TranscriptTimelineTests: XCTestCase {
    private let lisbon = TimeZone(identifier: "Europe/Lisbon")!

    private func date(_ hour: Int, _ minute: Int, _ second: Int, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: hour, minute: minute, second: second))!
    }

    func testARunsClockTimeBecomesTimeIntoTheAudio() {
        let start = date(11, 2, 0, in: lisbon)
        XCTAssertEqual(TranscriptTimeline.offset(of: "11:02:21", startedAt: start, timeZone: lisbon, duration: 84), 21)
        XCTAssertEqual(TranscriptTimeline.offset(of: "11:02:00", startedAt: start, timeZone: lisbon, duration: 84), 0)
        XCTAssertEqual(TranscriptTimeline.offset(of: "11:03", startedAt: start, timeZone: lisbon, duration: 84), 60)
    }

    func testATimeOutsideTheAudioIsNotOffered() {
        let start = date(11, 2, 0, in: lisbon)
        XCTAssertNil(TranscriptTimeline.offset(of: "11:05:00", startedAt: start, timeZone: lisbon, duration: 84))
        XCTAssertNil(TranscriptTimeline.offset(of: "11:01:59", startedAt: start, timeZone: lisbon, duration: 84),
                     "before the start would be almost a day in")
    }

    func testTheRecordingsOwnTimeZoneIsUsed() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let start = date(9, 30, 0, in: tokyo)
        XCTAssertEqual(TranscriptTimeline.offset(of: "09:30:31", startedAt: start, timeZone: tokyo, duration: 852), 31)
        XCTAssertNil(TranscriptTimeline.offset(of: "09:30:31", startedAt: start, timeZone: lisbon, duration: 852))
    }

    func testARecordingAcrossMidnight() {
        let start = date(23, 59, 30, in: lisbon)
        XCTAssertEqual(TranscriptTimeline.offset(of: "00:00:10", startedAt: start, timeZone: lisbon, duration: 120), 40)
    }

    func testUnreadableTimes() {
        let start = date(11, 2, 0, in: lisbon)
        for clock in ["", "11", "aa:bb:cc", "25:00:00", "11:61:00", "1:2:3:4"] {
            XCTAssertNil(TranscriptTimeline.offset(of: clock, startedAt: start, timeZone: lisbon, duration: 86_400), clock)
        }
    }
}
