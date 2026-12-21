import HuskeKit
import SwiftUI

/// "Transcription model": every model the engine knows, as a grouped list,
/// chosen with one plain button. The catalog, its order, the facts and the
/// evidence all come from `huske models` (ADR 0006); this sheet only lays
/// them out and runs `use`, `download` and `try`. A model that isn't on this
/// Mac is downloaded before it is chosen, never on the next recording.
struct ModelPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    @Environment(\.dismiss) private var dismiss
    /// A Try that would download the model first, waiting for a yes.
    @State private var confirmTry: TranscriptionModel?
    /// A model to delete from this Mac, waiting for a yes.
    @State private var confirmDelete: TranscriptionModel?

    var body: some View {
        let store = model.models
        VStack(spacing: 0) {
            Form {
                Section {
                    if let catalog = store.catalog {
                        ForEach(catalog.models, id: \.id) { item in
                            ModelRow(
                                item: item, language: language,
                                confirmTry: $confirmTry, confirmDelete: $confirmDelete)
                        }
                    } else if let error = store.loadError {
                        SettingsNoticeRow(
                            kind: .error,
                            text: "Couldn't list the models. \(CleanupWords.sentence(error))",
                            actionTitle: "Try Again"
                        ) {
                            Task { await store.refresh(binary: model.binaryURL) }
                        }
                    } else {
                        SettingsProgressRow(text: "Asking the engine for its models…")
                    }
                } header: {
                    header
                }
                AnotherModelSection()
            }
            .formStyle(.grouped)
            .buttonBorderShape(.capsule)
            .scrollContentBackground(.hidden)
            // Here, not beside the Try alert: one alert per view.
            .alert(
                confirmDelete.map { "Delete \($0.name) from this Mac?" } ?? "",
                isPresented: Binding(
                    get: { confirmDelete != nil },
                    set: { if !$0 { confirmDelete = nil } }),
                presenting: confirmDelete
            ) { item in
                Button("Delete", role: .destructive) {
                    Task { await store.delete(item.id, binary: model.binaryURL) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text(ModelWords.deleteMessage(item))
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") {
                    store.pickerVisible = false
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                // Escape, not Return: Return belongs to the repo field.
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 620)
        .background(Theme.canvas)
        .task {
            guard !rendering else { return }
            await store.refresh(binary: model.binaryURL)
        }
        .alert(
            confirmTry.map { "Download \($0.name) to try it?" } ?? "",
            isPresented: Binding(
                get: { confirmTry != nil },
                set: { if !$0 { confirmTry = nil } }),
            presenting: confirmTry
        ) { item in
            Button("Download and Try") {
                store.tryModel(item.id, binary: model.binaryURL)
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(
                item.sizeMB.map { "This downloads \(ModelWords.size(mb: $0)) first." }
                    ?? "This downloads the model first.")
        }
    }

    /// The saved language setting: what the engine will actually use.
    private var language: String {
        model.config.snapshot?.string("language") ?? ""
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Transcription model")
                .font(.ui(17, .semibold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.ui(12))
                .fontWeight(.regular)
                .foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if model.session.isBusy {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Theme.signal)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text("The current recording keeps its model. The next one uses your choice.")
                        .font(.ui(12))
                        .fontWeight(.regular)
                        .foregroundStyle(Theme.ink)
                }
                .padding(.top, 3)
            }
        }
        .padding(.bottom, 4)
    }

    private var subtitle: String {
        let code = ModelWords.baseCode(language)
        let when = "Your choice applies from the next recording."
        guard !code.isEmpty else {
            return "Turns what's said into text, on this Mac. \(when)"
        }
        let name = ModelWords.languageName(code, names: model.cleanup.languages)
        return "Turns what's said into text, on this Mac. Your language is set to \(name). \(when)"
    }
}

// MARK: - one model

/// A model as a Form row: what it is and the evidence on the left, with its
/// smaller actions as links under the facts; the one main action on the
/// right: Use, or Download and Use when it isn't on this Mac, or the state
/// that replaces it.
private struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let item: TranscriptionModel
    let language: String
    @Binding var confirmTry: TranscriptionModel?
    @Binding var confirmDelete: TranscriptionModel?

    var body: some View {
        let names = model.cleanup.languages
        let notCovered = ModelWords.notCovered(item, code: language, names: names)
        let dim = notCovered != nil && !item.inUse
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                title
                    .opacity(dim ? Self.dimmed : 1)
                if let notCovered {
                    Text(notCovered)
                        .font(.ui(12.5, .medium))
                        .foregroundStyle(Theme.ink)
                }
                description(names: names)
                    .opacity(dim ? Self.dimmed : 1)
                actions
                tryArea
                compactArea
                problems
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            stateColumn
                .frame(minWidth: 84, alignment: .trailing)
        }
        .padding(.vertical, 6)
    }

    private static let dimmed = 0.5

    // MARK: words

    private var title: Text {
        let name = Text(item.name)
            .font(.ui(13.5, .medium))
            .foregroundColor(Theme.ink)
        guard item.recommended else { return name }
        let recommended = Text("  ·  Recommended")
            .font(.ui(12.5))
            .foregroundColor(Theme.ink2)
        return Text("\(name)\(recommended)")
    }

    @ViewBuilder
    private func description(names: [LanguageInfo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !item.summary.isEmpty {
                Text(item.summary)
                    .font(.ui(12.5))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !item.inCatalog {
                Text(item.repo)
                    .font(.code(11.5))
                    .foregroundStyle(Theme.ink2)
                    .textSelection(.enabled)
            }
            if let note = ModelWords.rowNote(item, names: names) {
                Text(note)
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Each phrase holds together; the line wraps only between them.
            Text(
                ModelWords.rowFactParts(item, names: names)
                    .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
                    .joined(separator: " · ")
            )
            .font(.ui(11.5))
            .foregroundStyle(Theme.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 1)
            if let measured = item.measured {
                Text("Measured: \(measured)")
                    .font(.ui(11))
                    .foregroundStyle(Theme.ink2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !item.runtimeAvailable {
                Text("This engine can't run \(item.familyLabel) models. Updating it adds them.")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
            }
        }
    }

    // MARK: smaller actions

    /// Try and the compact build, as links under the facts, and Download
    /// for the model in use when it isn't here yet (a fresh install's
    /// default, or one chosen from the command line): every other row
    /// downloads as part of Download and Use.
    @ViewBuilder
    private var actions: some View {
        let store = model.models
        let canTry = item.runtimeAvailable && store.trying != item.id
        let canDownload =
            item.inUse && store.downloads[item.id] == nil && !item.downloaded
            && item.runtimeAvailable && store.trying != item.id
        let compact = compactAction
        // Not the model in use (the next recording would download it again),
        // nor one with something running on it.
        let canDelete =
            item.removable && !item.inUse && store.downloads[item.id] == nil
            && store.trying != item.id && store.compaction?.id != item.id
            && store.choosing != item.id
        if canTry || canDownload || compact != nil || canDelete {
            HStack(spacing: 14) {
                if canTry {
                    Button(store.tries[item.id] == nil ? "Try on This Mac" : "Try Again") {
                        if item.downloaded {
                            store.tryModel(item.id, binary: model.binaryURL)
                        } else {
                            confirmTry = item
                        }
                    }
                    .disabled(store.trying != nil)
                    .help("Transcribes a short made-up sample in your language, nothing you recorded.")
                }
                if canDownload {
                    Button(item.sizeMB.map { "Download (\(ModelWords.size(mb: $0)))" } ?? "Download") {
                        store.download(item.id, binary: model.binaryURL)
                    }
                    .help("Fetch it now, so the next recording doesn't wait for it.")
                }
                compact
                if canDelete {
                    deleteAction
                }
            }
            .buttonStyle(.pointingLink)
            .font(.ui(12))
            .padding(.top, 3)
        }
    }

    @ViewBuilder
    private var deleteAction: some View {
        let store = model.models
        if store.deleting == item.id {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Deleting…")
                    .foregroundStyle(Theme.ink2)
            }
        } else {
            Button(item.diskMB.map { "Delete (\(ModelWords.size(mb: $0)))" } ?? "Delete") {
                confirmDelete = item
            }
            // A running session keeps the model it started with, which may
            // no longer be the one in use.
            .disabled(store.deleting != nil || model.session.isBusy)
            .help(
                model.session.isBusy
                    ? "Delete it after this recording: it may be the model transcribing it."
                    : "Remove it from this Mac to free the space.")
        }
    }

    /// A full-precision Whisper model offers its compact version: the
    /// catalog's published 4-bit build when there is one, else a copy made
    /// on this Mac.
    private var compactAction: AnyView? {
        let store = model.models
        let busy = store.isChoosing || model.config.pendingWrites > 0
        guard item.quantizable, item.runtimeAvailable, store.compaction?.id != item.id else { return nil }
        if let compactID = item.compactID, let compact = store.catalog?.model(id: compactID) {
            guard !compact.inUse, store.downloads[compactID] == nil else { return nil }
            let size = compact.sizeMB.map { ModelWords.size(mb: $0) }
            return AnyView(
                Button(compact.downloaded ? "Use the 4-bit Build" : "Download and Use the 4-bit Build") {
                    choose(compact)
                }
                .disabled(busy)
                .help(
                    compact.downloaded || size == nil
                        ? "Switch to \(compact.name): about a third of the memory."
                        : "Downloads \(compact.name) (\(size!)), about a third of the memory, "
                            + "then switches to it."))
        }
        return AnyView(
            Button("Make a 4-bit Copy") {
                store.makeCompact(item.id, binary: model.binaryURL, config: model.config)
            }
            .disabled(busy || store.compaction != nil)
            .help(
                (item.downloaded ? "Writes" : "Downloads the original, then writes")
                    + " a 4-bit copy on this Mac, about a third of the memory, and uses it."))
    }

    // MARK: try

    @ViewBuilder
    private var tryArea: some View {
        let store = model.models
        if store.trying == item.id {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(item.downloaded ? "Transcribing a short sample…" : "Downloading, then transcribing a sample…")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
                Button("Stop") { store.cancelTry() }
                    .buttonStyle(.pointingLink)
                    .font(.ui(12))
            }
            .padding(.top, 6)
        } else {
            if let result = store.tries[item.id] {
                TrySampleView(result: result)
                    .padding(.top, 6)
            }
            if let error = store.tryErrors[item.id] {
                FieldNote("Couldn't try it. \(CleanupWords.sentence(error))", color: Theme.err)
                    .padding(.top, 2)
            }
        }
    }

    // MARK: compact copy

    /// Progress of a 4-bit copy of this model, or of its published 4-bit
    /// build on the way to being chosen, or why either failed.
    @ViewBuilder
    private var compactArea: some View {
        let store = model.models
        if let compactID = item.compactID, let download = store.downloads[compactID] {
            HStack(spacing: 8) {
                StateRing(kind: .progress(download.fraction), size: 10)
                Text("Downloading the 4-bit build")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
                if let fraction = download.fraction {
                    Text("\(Int((fraction * 100).rounded(.down)))%")
                        .font(.figures(12))
                        .foregroundStyle(Theme.ink)
                }
                Button("Stop") { store.cancelDownload(compactID) }
                    .buttonStyle(.pointingLink)
                    .font(.ui(12))
                    .help("Stop downloading and keep the current model.")
            }
            .padding(.top, 6)
        } else if let compactID = item.compactID, let error = store.downloadErrors[compactID] {
            FieldNote("Couldn't download the 4-bit build. \(error)", color: Theme.err)
                .padding(.top, 2)
        } else if let job = store.compaction, job.id == item.id {
            HStack(spacing: 8) {
                let downloading = job.stage == "download" && job.download.fraction != nil
                StateRing(kind: .progress(downloading ? job.download.fraction : nil), size: 10)
                if downloading, let fraction = job.download.fraction {
                    Text("Downloading the original")
                        .font(.ui(12))
                        .foregroundStyle(Theme.ink2)
                    Text("\(Int((fraction * 100).rounded(.down)))%")
                        .font(.figures(12))
                        .foregroundStyle(Theme.ink)
                } else {
                    Text(item.downloaded || job.stage == "quantize"
                         ? "Writing the 4-bit copy…" : "Downloading the original…")
                        .font(.ui(12))
                        .foregroundStyle(Theme.ink2)
                }
                Button("Stop") { store.cancelCompact() }
                    .buttonStyle(.pointingLink)
                    .font(.ui(12))
            }
            .padding(.top, 6)
        } else if let error = store.compactErrors[item.id] {
            FieldNote("Couldn't make the copy. \(CleanupWords.sentence(error))", color: Theme.err)
                .padding(.top, 2)
        }
    }

    // MARK: errors
    // The engine's `notes` after a choice (first-use download, running
    // session) are not repeated here: the row's Download action and the
    // header's recording line already say both.

    @ViewBuilder
    private var problems: some View {
        let store = model.models
        if let error = store.useErrors[item.id] {
            Text(verbatim: CleanupWords.sentence(error))
                .font(.ui(12))
                .foregroundStyle(Theme.err)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let error = store.downloadErrors[item.id] {
            FieldNote("Couldn't download it. \(CleanupWords.sentence(error))", color: Theme.err)
        }
        if let error = store.deleteErrors[item.id] {
            FieldNote("Couldn't delete it. \(error)", color: Theme.err)
        }
    }

    // MARK: state, on the right

    private var stateColumn: some View {
        let store = model.models
        return VStack(alignment: .trailing, spacing: 6) {
            if item.inUse {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.ink2)
                        .accessibilityHidden(true)
                    Text("In use")
                        .font(.ui(12.5, .medium))
                        .foregroundStyle(Theme.ink)
                }
                .padding(.vertical, 3)
            } else if store.choosing == item.id {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Choosing…")
                        .font(.ui(12))
                        .foregroundStyle(Theme.ink2)
                }
                .padding(.vertical, 3)
            } else if store.downloads[item.id] == nil {
                Button(item.downloaded ? "Use" : "Download and Use") { choose(item) }
                    // `models use` writes the config file itself; let queued
                    // `config set` writes land first.
                    .disabled(
                        !item.runtimeAvailable || store.isChoosing || model.config.pendingWrites > 0)
                    .help(useHelp)
            }
            if let download = store.downloads[item.id] {
                let choosing = store.fetching?.id == item.id
                HStack(spacing: 6) {
                    StateRing(kind: .progress(download.fraction), size: 11)
                    if let fraction = download.fraction {
                        Text("\(Int((fraction * 100).rounded(.down)))%")
                            .font(.figures(12))
                            .foregroundStyle(Theme.ink)
                    } else {
                        Text("Downloading")
                            .font(.ui(12))
                            .foregroundStyle(Theme.ink2)
                    }
                }
                .padding(.vertical, 3)
                .help(choosing ? "Downloading. Huske switches to it when it's done." : "Downloading.")
                Button("Cancel") { store.cancelDownload(item.id) }
                    .buttonStyle(.pointingLink)
                    .font(.ui(12))
                    .help(
                        choosing
                            ? "Stop downloading and keep the current model. The next try picks up where it stopped."
                            : "Stop downloading. The next try picks up where it stopped.")
            }
        }
    }

    private var useHelp: String {
        if item.downloaded { return "Use it from the next recording." }
        let size = item.sizeMB.map { " (\(ModelWords.size(mb: $0)))" } ?? ""
        return "Downloads it\(size), then uses it from the next recording. "
            + "Until then, the current model stays."
    }

    /// Use a model on this Mac; download one that isn't, then use it.
    private func choose(_ target: TranscriptionModel) {
        let store = model.models
        if target.downloaded {
            Task { await store.use(target.id, binary: model.binaryURL, config: model.config) }
        } else {
            store.downloadAndUse(target.id, binary: model.binaryURL, config: model.config)
        }
    }
}

// MARK: - a Try result

/// "12.8× real time · loads in 2.8s", then what the model heard, set in
/// the reading face like every other thing someone said.
private struct TrySampleView: View {
    let result: ModelTryResult

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            speed
            if !result.text.isEmpty {
                Text(ModelWords.excerpt(result.text))
                    .font(.reading(13))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var speed: Text {
        ModelWords.tryPieces(result).reduce(Text("")) { line, piece in
            let next = Text(piece.text).font(piece.number ? .figures(11.5, .medium) : .ui(11.5))
            return Text("\(line)\(next)")
        }
        .foregroundColor(Theme.ink2)
    }
}

// MARK: - another model

private struct AnotherModelSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.models
        let draft = store.customDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        Section {
            HStack(spacing: 8) {
                ModelRepoField(
                    text: Binding(get: { store.customDraft }, set: { store.customDraft = $0 }),
                    prompt: "owner/model-name"
                ) { use(draft) }
                if let fetch = store.fetching, fetch.custom {
                    let fraction = store.downloads[fetch.id]?.fraction
                    StateRing(kind: .progress(fraction), size: 11)
                    Text(fraction.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? "Downloading")
                        .font(fraction == nil ? .ui(12) : .figures(12))
                        .foregroundStyle(fraction == nil ? Theme.ink2 : Theme.ink)
                    Button("Cancel") { store.cancelDownload(fetch.id) }
                        .help("Stop downloading and keep the current model.")
                } else if store.choosing != nil, store.choosing == draft {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Use") { use(draft) }
                        .disabled(draft.isEmpty || store.isChoosing || model.config.pendingWrites > 0)
                        .help("Downloads it first if it isn't on this Mac, then uses it from the next recording.")
                }
            }
            if store.convertible != nil {
                ConvertRow()
            } else if let error = store.customError {
                SettingsNoticeRow(kind: .error, text: error)
            }
        } header: {
            SettingsSectionHeader(
                title: "Another model",
                detail: "A Hugging Face repo (owner/name) or its link, or a folder on this Mac.")
        } footer: {
            FormNote(familiesLine)
        }
    }

    private var familiesLine: String {
        let labels = model.models.catalog?.families.map(\.label) ?? []
        let named: String
        switch labels.count {
        case 0: named = "Cohere Transcribe, Parakeet and Whisper"
        case 1: named = labels[0]
        default: named = labels.dropLast().joined(separator: ", ") + " and " + labels[labels.count - 1]
        }
        return "New models of the \(named) famil\(labels.count == 1 ? "y" : "ies") work without an app update."
    }

    /// Download first (a folder, or a repo already here, answers at once),
    /// then use: the engine checks the repo before it fetches anything.
    private func use(_ value: String) {
        guard !value.isEmpty, model.config.pendingWrites == 0 else { return }
        model.models.downloadAndUse(value, custom: true, binary: model.binaryURL, config: model.config)
    }
}

/// Offered when the repo is a Whisper fine-tune in the transformers layout
/// (most language fine-tunes are): Huske converts it once into its own
/// models folder, then uses it.
private struct ConvertRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.models
        LabeledContent {
            if let progress = store.conversion {
                HStack(spacing: 8) {
                    StateRing(kind: .progress(progress.fraction), size: 10)
                    Text(progress.fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "Starting")
                        .font(.figures(12))
                        .foregroundStyle(Theme.ink)
                    Button("Cancel") { store.cancelConversion() }
                }
            } else {
                Button("Convert and Use") {
                    store.convertAndUse(binary: model.binaryURL, config: model.config)
                }
            }
        } label: {
            Text("Convert this fine-tune")
            Text(
                "It's a Whisper fine-tune in a format Huske converts once: it downloads the "
                    + "original and keeps a copy for this Mac.")
            if let error = store.conversionError {
                SettingDetail(error, color: Theme.err)
            }
        }
    }
}

/// A one-line field for a repo id or a folder path (mono: it is an
/// identifier). Under the offscreen renderer it draws its text or prompt.
private struct ModelRepoField: View {
    @Binding var text: String
    let prompt: String
    let onSubmit: () -> Void

    @Environment(\.screenRendering) private var rendering

    var body: some View {
        if rendering {
            Text(text.isEmpty ? prompt : text)
                .font(.code(12))
                .foregroundStyle(text.isEmpty ? Theme.ink3 : Theme.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            TextField("", text: $text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(.code(12))
                .accessibilityLabel("Hugging Face repo or folder")
                .onSubmit(onSubmit)
        }
    }
}
