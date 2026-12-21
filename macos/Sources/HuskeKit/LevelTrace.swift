// The live trace's memory. It belongs to the session, not to the screen that
// draws it: the level is recorded as snapshots arrive, whether or not the Now
// screen is showing, so leaving it and coming back finds the line where it
// would have been instead of a fresh, flat one.

import Foundation

@MainActor
public final class LevelTrace {
    public struct Trace: Sendable, Equatable {
        public let samples: [Double]
        /// How many samples were ever taken, so the shape travels with them.
        public let seq: Int

        public init(samples: [Double], seq: Int) {
            self.samples = samples
            self.seq = seq
        }
    }

    public static let capacity = 320
    public static let rate = 30.0
    /// A level older than this means the engine went quiet (or away); the
    /// trace reads it as silence rather than holding the last value forever.
    static let staleAfter: TimeInterval = 1.0
    /// Enough history to rebuild the whole visible line (capacity / rate).
    static let window: TimeInterval = Double(capacity) / rate + 1

    private struct Entry {
        let at: Date
        let db: Double
    }

    private var history: [Entry] = []
    /// Starts full and silent, so the line spans the width from the first
    /// frame instead of growing in from the right.
    private var samples = [Double](repeating: 0, count: capacity)
    private var seq = 0
    private var meter = SmoothedMeter(attackTau: 0.05, releaseTau: 0.22)
    private var last: Date?

    public init() {}

    /// The level the engine reported at `at`. Callers pass -120 while audio
    /// isn't moving (paused, stopping, idle).
    public func record(db: Double, at: Date) {
        if let newest = history.last, at < newest.at { return }
        history.append(Entry(at: at, db: db))
        let cutoff = at.addingTimeInterval(-Self.window)
        if let keep = history.firstIndex(where: { $0.at >= cutoff }), keep > 0 {
            history.removeFirst(keep)
        }
    }

    /// Samples up to `now` at 30 per second, each from the level recorded at
    /// its own moment, so a gap (the screen was away) is filled with what was
    /// actually heard, not with the current level smeared across it.
    public func advance(to now: Date) -> Trace {
        guard let last else {
            self.last = now
            meter.step(targetDb: db(at: now), now: now)
            return Trace(samples: samples, seq: seq)
        }
        let due = Int(now.timeIntervalSince(last) * Self.rate)
        guard due > 0 else { return Trace(samples: samples, seq: seq) }

        let taken = min(due, Self.capacity)
        // Past a full line's worth, only the newest line can still be seen.
        let start = due > Self.capacity
            ? now.addingTimeInterval(-Double(taken) / Self.rate)
            : last
        for i in 1...taken {
            let t = start.addingTimeInterval(Double(i) / Self.rate)
            meter.step(targetDb: db(at: t), now: t)
            samples.append(meter.level)
            seq += 1
        }
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
        self.last = due > Self.capacity ? now : last.addingTimeInterval(Double(due) / Self.rate)
        return Trace(samples: samples, seq: seq)
    }

    /// The newest recorded level at or before `t`; silence when there is none
    /// or it has gone stale.
    func db(at t: Date) -> Double {
        for entry in history.reversed() where entry.at <= t {
            return t.timeIntervalSince(entry.at) <= Self.staleAfter ? entry.db : -120
        }
        return -120
    }

    /// Someone talking, for the offscreen renderer.
    public static let preview: Trace = {
        let samples = (0..<capacity).map { i -> Double in
            let t = Double(i)
            let phrase = max(0, sin(t * 0.045) * 0.8 + sin(t * 0.13) * 0.35)
            return min(1, 0.18 + phrase * 0.62)
        }
        return Trace(samples: samples, seq: capacity)
    }()
}
