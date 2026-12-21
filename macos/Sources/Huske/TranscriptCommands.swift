import AppKit
import HuskeKit
import SwiftUI

/// The conversation on screen in Transcripts, as the menu bar's commands
/// see it: Edit › Copy Transcript and View › Show Original. The document
/// publishes it (`focusedSceneValue`) while it has text to offer.
struct TranscriptDocumentCommands {
    /// The conversation as plain text, as Copy Transcript puts it on the
    /// pasteboard.
    var text: String
    /// Whether the cleanup kept an original to show.
    var hasOriginal: Bool
    var showingOriginal: Bool
    var toggleOriginal: @MainActor () -> Void
}

private struct TranscriptDocumentKey: FocusedValueKey {
    typealias Value = TranscriptDocumentCommands
}

extension FocusedValues {
    var transcriptDocument: TranscriptDocumentCommands? {
        get { self[TranscriptDocumentKey.self] }
        set { self[TranscriptDocumentKey.self] = newValue }
    }
}

enum TranscriptPasteboard {
    /// Replaces the pasteboard with the conversation's text.
    @MainActor
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Every control in the Transcripts toolbar has a menu command too (HIG,
/// Toolbars): Copy Transcript under Edit, Show Original under View.
struct TranscriptMenuCommands: Commands {
    @FocusedValue(\.transcriptDocument) private var document

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Copy Transcript") {
                if let document { TranscriptPasteboard.copy(document.text) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(document == nil)
        }
        CommandGroup(before: .toolbar) {
            Button(document?.showingOriginal == true ? "Show Cleaned" : "Show Original") {
                document?.toggleOriginal()
            }
            .disabled(document?.hasOriginal != true)
            Divider()
        }
    }
}
