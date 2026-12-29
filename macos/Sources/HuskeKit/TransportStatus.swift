import Foundation

/// What the toolbar's record control shows: Record, a session starting, the
/// transport while it records or is paused, finishing, or a failure. One
/// value per shape, so the control morphs only when the shape changes.
public enum TransportStatus: Equatable, Sendable {
    case idle
    case starting
    /// The engine runs but has not reported a recording yet.
    case connecting
    case recording
    case paused
    /// Stop was asked for; the engine is transcribing what is left.
    case finishing
    case failed

    public init(phase: SessionController.Phase, snapshot: ControlSnapshot?) {
        switch phase {
        case .idle: self = .idle
        case .launching: self = .starting
        case .failed: self = .failed
        case .active:
            guard let snapshot else {
                self = .connecting
                return
            }
            if snapshot.stopping {
                self = .finishing
            } else if snapshot.paused {
                self = .paused
            } else {
                self = snapshot.recording ? .recording : .connecting
            }
        }
    }
}
