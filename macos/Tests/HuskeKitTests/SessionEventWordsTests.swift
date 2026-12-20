import XCTest

@testable import HuskeKit

final class SessionEventWordsTests: XCTestCase {
    func testChunkLinesBecomePieces() {
        XCTAssertEqual(
            SessionEventWords.plain("chunk 002 queued for transcription"),
            "Piece 2 is waiting to be transcribed")
        XCTAssertEqual(
            SessionEventWords.plain("chunk 001 → 093012_8a3f2c19_001.md"), "Piece 1 transcribed")
        XCTAssertEqual(
            SessionEventWords.plain("chunk 004 -> 101210_8a3f2c19_004.md"), "Piece 4 transcribed")
        XCTAssertEqual(
            SessionEventWords.plain("chunk 012 cleaned up with Apple Intelligence"),
            "Piece 12 cleaned up with Apple Intelligence")
        XCTAssertEqual(
            SessionEventWords.plain("chunk 003 failed: out of memory"), "Piece 3 failed: out of memory")
        XCTAssertEqual(
            SessionEventWords.plain("chunk 005 produced no transcript path"),
            "Piece 5 produced no transcript")
    }

    func testOtherLinesAreOnlyCapitalized() {
        XCTAssertEqual(SessionEventWords.plain("microphone reopened"), "Microphone reopened")
        XCTAssertEqual(SessionEventWords.plain("Sync finished"), "Sync finished")
    }
}
