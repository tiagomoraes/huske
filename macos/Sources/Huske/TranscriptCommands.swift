import AppKit
import HuskeKit
import SwiftUI

/// The conversation open in Transcripts, as everything outside the document
/// sees it: the toolbar's Copy and More, ⌘C on the list, and the menu bar's
/// Copy Transcript and Show Original. The document fills it in as it loads;
/// Transcripts owns it, so the toolbar can sit before search and Record.
@MainActor
@Observable
final class TranscriptReader {
    /// What the transcriber heard instead of the cleaned-up text.
    var showOriginal = false
    var showMarkdown = false
    /// Whether the cleanup kept an original to show.
    private(set) var hasOriginal = false
    /// The files on screen; empty while nothing is loaded.
    private(set) var urls: [URL] = []
    /// A moment of "copied" on the toolbar's Copy.
    private(set) var copied = false

    @ObservationIgnored private var text: () -> String = { "" }
    @ObservationIgnored private var copyReset: Task<Void, Never>?

    var hasDocument: Bool { !urls.isEmpty }

    /// The document as loaded: its files, whether it has an original, and
    /// how to put the text on screen into words (read when copied, not
    /// before: a long conversation is a long string).
    func show(urls: [URL], hasOriginal: Bool, text: @escaping () -> String) {
        if self.urls != urls { self.urls = urls }
        if self.hasOriginal != hasOriginal { self.hasOriginal = hasOriginal }
        self.text = text
    }

    /// A different conversation starts on its cleaned text, as itself.
    func reset() {
        showOriginal = false
        showMarkdown = false
    }

    func clear() {
        show(urls: [], hasOriginal: false) { "" }
    }

    var plainText: String { text() }

    func copy() {
        guard hasDocument else { return }
        TranscriptPasteboard.copy(text())
        copied = true
        copyReset?.cancel()
        copyReset = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.copied = false
        }
    }

    func toggleOriginal() {
        guard hasOriginal else { return }
        withMotion(Theme.ease) { showOriginal.toggle() }
    }
}

private struct TranscriptReaderKey: FocusedValueKey {
    typealias Value = TranscriptReader
}

extension FocusedValues {
    /// The open conversation, for the menu bar's commands.
    var transcriptReader: TranscriptReader? {
        get { self[TranscriptReaderKey.self] }
        set { self[TranscriptReaderKey.self] = newValue }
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
    @FocusedValue(\.transcriptReader) private var reader

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Copy Transcript") { reader?.copy() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(reader?.hasDocument != true)
        }
        CommandGroup(before: .toolbar) {
            Button(reader?.showOriginal == true ? "Show Cleaned" : "Show Original") {
                reader?.toggleOriginal()
            }
            .disabled(reader?.hasOriginal != true)
            Divider()
        }
    }
}
