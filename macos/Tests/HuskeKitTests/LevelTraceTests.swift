import Foundation
import XCTest

@testable import HuskeKit

@MainActor
final class LevelTraceTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    /// Snapshots every 125 ms (8 Hz), loud for `loud` and silent otherwise.
    private func feed(_ trace: LevelTrace, from: Double, to: Double, db: (Double) -> Double) {
        var s = from
        while s < to {
            trace.record(db: db(s), at: t0.addingTimeInterval(s))
            s += 0.125
        }
    }

    func testGapIsFilledWithWhatWasHeardNotTheCurrentLevel() {
        let trace = LevelTrace()
        _ = trace.advance(to: t0)
        // Loud for the first two seconds away, silent for the next two.
        feed(trace, from: 0, to: 4) { $0 < 2 ? -6 : -120 }

        let back = trace.advance(to: t0.addingTimeInterval(4))
        XCTAssertEqual(back.seq, 120)
        let recent = back.samples.suffix(120)
        let loudHalf = recent.prefix(60).max() ?? 0
        let quietTail = recent.suffix(10).max() ?? 1
        XCTAssertGreaterThan(loudHalf, 0.8, "the speech heard while away is in the line")
        XCTAssertLessThan(quietTail, 0.01, "and the silence after it")
    }

    func testLongAbsenceRebuildsOnlyTheVisibleLine() {
        let trace = LevelTrace()
        _ = trace.advance(to: t0)
        feed(trace, from: 0, to: 60) { _ in -12 }

        let back = trace.advance(to: t0.addingTimeInterval(60))
        XCTAssertEqual(back.samples.count, LevelTrace.capacity)
        XCTAssertGreaterThan(back.samples.min() ?? 0, 0.7, "the whole line is the recent level")
    }

    func testStaleLevelReadsAsSilence() {
        let trace = LevelTrace()
        trace.record(db: 0, at: t0)
        XCTAssertEqual(trace.db(at: t0.addingTimeInterval(0.5)), 0)
        XCTAssertEqual(trace.db(at: t0.addingTimeInterval(5)), -120)
        XCTAssertEqual(trace.db(at: t0.addingTimeInterval(-1)), -120)
    }

    func testHistoryIsBounded() {
        let trace = LevelTrace()
        feed(trace, from: 0, to: 600) { _ in -20 }
        // Old entries are dropped: a level from ten minutes ago is gone.
        XCTAssertEqual(trace.db(at: t0.addingTimeInterval(1)), -120)
        XCTAssertEqual(trace.db(at: t0.addingTimeInterval(599.9)), -20)
    }

    func testSessionRecordsTheLevelOnlyWhileAudioMoves() {
        func snapshot(paused: Bool) -> ControlSnapshot {
            ControlSnapshot(
                sessionId: "20260721T090000_abcd", recording: true, paused: paused,
                stopping: false, currentChunkSeq: 1, queueDepth: 0,
                screenshotsEnabled: false, distillEnabled: false,
                peakMicDb: -3, peakSystemDb: -40)
        }
        let session = SessionController()
        session.ingest(message: .state(snapshot(paused: false)))
        XCTAssertEqual(session.levelTrace.db(at: Date()), -3, "the louder source")
        session.ingest(message: .state(snapshot(paused: true)))
        XCTAssertEqual(session.levelTrace.db(at: Date()), -120, "paused is silence")
    }
}
