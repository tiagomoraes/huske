import SwiftUI

/// Streams `huske recover` output: transcribes audio a crash left behind,
/// without starting a new recording.
struct RecoverSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Offscreen renders only: the model keeps the real run to itself.
    var preview: Preview?

    struct Preview {
        var log: [String]
        var running: Bool
        var exitCode: Int32?
    }

    private var log: [String] { preview?.log ?? model.recoverLog }
    private var running: Bool { preview?.running ?? model.recoverRunning }
    private var exitCode: Int32? { preview.map(\.exitCode) ?? model.recoverExitCode }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recover audio")
                    .font(.ui(20, .semibold))
                    .kerning(-0.3)
                    .foregroundStyle(Theme.ink)
                Text(
                    "Looks for audio an earlier crash left behind and transcribes it. "
                        + "Nothing new is recorded."
                )
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 18)

            InstallConsole(
                lines: log, height: 240,
                placeholder: running ? "Waiting for the engine…" : "No output.")

            HStack(spacing: 10) {
                status
                Spacer()
                Button(running ? "Run in Background" : "Done") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .help(running ? "Close this; recovery keeps going" : "")
            }
            .padding(.top, 18)
        }
        .padding(24)
        .frame(width: 540)
        .background(Theme.canvas)
        .animation(Theme.ease, value: running)
    }

    @ViewBuilder
    private var status: some View {
        if running {
            HStack(spacing: 8) {
                StateRing(kind: .progress(nil), size: 12)
                Text("Recovering…")
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
            }
        } else if let code = exitCode {
            HStack(spacing: 8) {
                StateRing(kind: code == 0 ? .done : .failed, size: 12)
                Text(code == 0 ? "Finished" : "Finished with problems (exit \(code))")
                    .font(.ui(13))
                    .foregroundStyle(code == 0 ? Theme.ink2 : Theme.warn)
            }
        }
    }
}
