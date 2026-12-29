import XCTest

@testable import HuskeKit

final class TransportStatusTests: XCTestCase {
    func testPhasesWithoutASnapshot() {
        XCTAssertEqual(TransportStatus(phase: .idle, snapshot: nil), .idle)
        XCTAssertEqual(TransportStatus(phase: .launching(status: "loading model…"), snapshot: nil), .starting)
        XCTAssertEqual(TransportStatus(phase: .failed("boom"), snapshot: nil), .failed)
        XCTAssertEqual(TransportStatus(phase: .active(attached: false), snapshot: nil), .connecting)
    }

    func testAnActiveSessionFollowsItsSnapshot() {
        let active = SessionController.Phase.active(attached: true)
        XCTAssertEqual(TransportStatus(phase: active, snapshot: snapshot()), .recording)
        XCTAssertEqual(TransportStatus(phase: active, snapshot: snapshot(recording: false)), .connecting)
        XCTAssertEqual(TransportStatus(phase: active, snapshot: snapshot(paused: true)), .paused)
        // Finishing wins over paused: a paused session can be stopped.
        XCTAssertEqual(TransportStatus(phase: active, snapshot: snapshot(paused: true, stopping: true)), .finishing)
    }

    func testIdleIgnoresAStaleSnapshot() {
        XCTAssertEqual(TransportStatus(phase: .idle, snapshot: snapshot()), .idle)
    }

    private func snapshot(recording: Bool = true, paused: Bool = false, stopping: Bool = false) -> ControlSnapshot {
        ControlSnapshot(
            sessionId: "20260721T090000_abcd",
            recording: recording,
            paused: paused,
            stopping: stopping,
            currentChunkSeq: 1,
            queueDepth: 0,
            screenshotsEnabled: false,
            distillEnabled: false)
    }
}
