import XCTest

@testable import HuskeKit

final class CleanupDiffTests: XCTestCase {
    private func changed(_ cleaned: String, _ heard: String) -> [String] {
        CleanupDiff.changedSpans(cleaned: cleaned, heard: heard).map { String(cleaned[$0]) }
    }

    func testCaseAndPunctuationAloneAreNotChanges() {
        XCTAssertEqual(
            changed("Agreed. I'll move it to Monday.", "agreed i'll move it to monday"), [])
    }

    func testAMisheardWordIsMarked() {
        XCTAssertEqual(
            changed(
                "I'll move the Kubernetes upgrade to Monday.",
                "i'll move the cube ernetes upgrade to monday"),
            ["Kubernetes"])
    }

    func testAdjacentChangedWordsMergeIntoOneSpan() {
        XCTAssertEqual(
            changed(
                "Can you post the OKR dashboard link?",
                "can you post the okay are dash board link"),
            ["OKR dashboard"])
    }

    func testSeparateChangesStaySeparate() {
        XCTAssertEqual(
            changed("Ship on Friday, review on Tuesday.", "ship on friyay review on chewsday"),
            ["Friday,", "Tuesday."])
    }

    func testNothingHeardMarksEveryWord() {
        XCTAssertEqual(changed("Hello there", ""), ["Hello there"])
    }

    func testEmptyCleanedTextHasNoSpans() {
        XCTAssertEqual(changed("", "something was said"), [])
    }

    func testTooLongToCompareMarksNothing() {
        let long = Array(repeating: "word", count: 600).joined(separator: " ")
        XCTAssertEqual(
            CleanupDiff.changedSpans(cleaned: long + " new", heard: long, limit: 1000).count, 0)
    }
}
