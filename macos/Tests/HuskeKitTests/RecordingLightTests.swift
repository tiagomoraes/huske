import XCTest

@testable import HuskeKit

final class RecordingLightTests: XCTestCase {
    func testOffWithoutAnOpenSession() {
        XCTAssertEqual(RecordingLight(busy: false, snapshot: nil), .off)
        // A finished session's last snapshot lights nothing.
        XCTAssertEqual(RecordingLight(busy: false, snapshot: snapshot()), .off)
    }

    func testOffWhileTheEngineStartsAndBeforeItRecords() {
        XCTAssertEqual(RecordingLight(busy: true, snapshot: nil), .off)
        XCTAssertEqual(RecordingLight(busy: true, snapshot: snapshot(recording: false)), .off)
    }

    func testLitWhileRecordingAndDimmedWhilePaused() {
        XCTAssertEqual(RecordingLight(busy: true, snapshot: snapshot()), .lit)
        XCTAssertEqual(RecordingLight(busy: true, snapshot: snapshot(paused: true)), .dimmed)
    }

    private func snapshot(recording: Bool = true, paused: Bool = false) -> ControlSnapshot {
        ControlSnapshot(
            sessionId: "20260721T090000_abcd",
            recording: recording,
            paused: paused,
            stopping: false,
            currentChunkSeq: 1,
            queueDepth: 0,
            screenshotsEnabled: false,
            distillEnabled: false)
    }
}
