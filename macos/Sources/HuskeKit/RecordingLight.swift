import Foundation

/// The recording light the app shows away from the session's own controls:
/// the dot beside Now in the sidebar and the one on the Dock icon. Lit while
/// a session records, dimmed while it is paused, off otherwise. Red is the
/// only colour it has, and it means recording.
public enum RecordingLight: Equatable, Sendable {
    case off
    case lit
    case dimmed

    /// `busy` is whether a session is open (`SessionController.isBusy`):
    /// a snapshot left over from a finished session lights nothing.
    public init(busy: Bool, snapshot: ControlSnapshot?) {
        guard busy, let snapshot, snapshot.recording else {
            self = .off
            return
        }
        self = snapshot.paused ? .dimmed : .lit
    }
}
