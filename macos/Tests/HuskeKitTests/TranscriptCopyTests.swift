import XCTest

@testable import HuskeKit

final class TranscriptCopyTests: XCTestCase {
    func testSpeakerLabels() {
        XCTAssertEqual(TranscriptCopy.speakerLabel(run(.mic)), "You")
        XCTAssertEqual(TranscriptCopy.speakerLabel(run(.system)), "Remote")
        XCTAssertEqual(TranscriptCopy.speakerLabel(run(.micEcho)), "Echo")
        XCTAssertEqual(TranscriptCopy.speakerLabel(run(.unknown)), "")
        XCTAssertEqual(TranscriptCopy.speakerLabel(run(.system, speaker: "Ana Ruiz")), "Ana Ruiz")
    }

    func testPlainTextLeadsEachParagraphWithItsSpeaker() {
        let text = TranscriptCopy.plainText([
            run(.system, "Shall we start?", speaker: "Ana"),
            run(.mic, "Yes."),
            run(.unknown, "Unattributed line."),
        ])
        XCTAssertEqual(text, "Ana: Shall we start?\n\nYou: Yes.\n\nUnattributed line.")
    }

    func testPlainTextOfNoRunsIsEmpty() {
        XCTAssertEqual(TranscriptCopy.plainText([]), "")
    }

    private func run(_ source: TranscriptRun.Source, _ text: String = "Hello", speaker: String? = nil) -> TranscriptRun {
        TranscriptRun(index: 0, time: "09:30:00", source: source, text: text, speaker: speaker)
    }
}
