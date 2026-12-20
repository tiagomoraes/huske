import HuskeKit
import SwiftUI

/// The custom dictionary: words to spell your way (`vocabulary`) as a wrapping
/// flow of reorderable pills, and fixed corrections (`vocabulary_replacements`)
/// as an inline composer above a scannable rule list. The engine decides what
/// each list does per transcription model (`dictionary` in `huske models`:
/// `prompt`, `boost` or `none`); this card only edits them and says so.
struct DictionaryCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering

    // MARK: words state
    @State private var wordDraft = ""
    @FocusState private var wordInputFocused: Bool
    @State private var editingWord: String?
    @State private var highlightedWord: String?
    @State private var highlightWordTask: Task<Void, Never>?
    @State private var dropTargetedWord: String?

    // MARK: corrections state
    @State private var newHeard = ""
    @State private var newWritten = ""
    @State private var editingCorrectionKey: String?
    @State private var editHeard = ""
    @State private var editWritten = ""
    @State private var cancellingCorrectionEdit = false
    @State private var highlightedCorrectionKey: String?
    @State private var highlightCorrectionTask: Task<Void, Never>?
    @FocusState private var correctionFocus: CorrectionFocus?

    private enum CorrectionFocus: Hashable {
        case newHeard, newWritten
        case editHeard, editWritten
    }

    private struct CorrectionEntry: Identifiable, Equatable {
        let heard: String
        let written: String
        var id: String { heard }
    }

    private static let arrowWidth: CGFloat = 14
    private static let actionWidth: CGFloat = 52
    private static let wordsScrollThreshold = 48
    private static let correctionsScrollThreshold = 10

    var body: some View {
        let config = model.config
        let words = config.stringList("vocabulary")
        let table = config.stringMap("vocabulary_replacements")
        // What the dictionary does depends on the model in use; the engine
        // name stands in when the catalog isn't known (older engines).
        let current = model.capabilities?.modelsCLI == true ? model.models.current : nil
        let engine = config.string("asr_engine", default: "parakeet")
        let mode = current?.dictionary ?? (engine == "whisper" ? "prompt" : "boost")

        Card {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    SectionLabel("Dictionary")
                    Text("Names, products and jargon you want spelled your way.")
                        .font(.brandSans(12))
                        .foregroundStyle(Theme.fgMuted)
                }

                wordsSection(words: words, config: config, current: current, mode: mode)

                hairline

                correctionsSection(table: table, config: config)

                if mode == "boost" {
                    hairline
                    SettingToggle(
                        isOn: config.boolBinding("parakeet_word_boost"),
                        title: "Listen for these words while transcribing",
                        subtitle: "Spells more of them right; transcription takes about four times longer.")
                }
            }
        }
    }

    private var hairline: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }

    // MARK: - words section

    private func wordsSection(
        words: [String], config: ConfigStore, current: TranscriptionModel?, mode: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(
                "Words",
                explicit: config.isExplicit("vocabulary"),
                count: words.isEmpty ? nil : "\(words.count) \(words.count == 1 ? "word" : "words")")

            HStack(spacing: 8) {
                InlineField(
                    text: $wordDraft,
                    prompt: words.isEmpty
                        ? "Add a word — e.g. Kubernetes, OKR, Marta Ribeiro"
                        : "Add a word…",
                    isFocused: wordInputFocused
                ) {
                    commitWordDraft()
                }
                .focused($wordInputFocused)
                .onChange(of: wordDraft) { oldValue, newValue in
                    handleWordDraftChange(from: oldValue, to: newValue)
                }
                .onChange(of: wordInputFocused) { _, focused in
                    if !focused, !CleanupWords.normalizedEntry(wordDraft).isEmpty {
                        commitWordDraft()
                    }
                }

                Button {
                    commitWordDraft()
                } label: {
                    Text("Add")
                        .padding(.vertical, 1)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(size: .small))
                .frame(width: Self.actionWidth)
                .disabled(CleanupWords.normalizedEntry(wordDraft).isEmpty)
            }

            if !words.isEmpty {
                wordCloud(words)
            }

            FieldNote(
                current.map(ModelWords.dictionaryNote)
                    ?? (mode == "prompt"
                        ? "Most important first; drag to reorder. "
                            + "Whisper also hears these more readily."
                        : "Most important first — press Return to add, drag to reorder."))
                .frame(maxWidth: 520, alignment: .leading)
        }
    }

    @ViewBuilder
    private func wordCloud(_ words: [String]) -> some View {
        let flow = FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(words, id: \.self) { word in
                wordPill(for: word, in: words)
            }
        }
        .padding(.top, 2)

        if !rendering && words.count > Self.wordsScrollThreshold {
            ScrollView {
                flow
                    .padding(.trailing, 6)
            }
            .frame(maxHeight: 240)
        } else {
            flow
        }
    }

    @ViewBuilder
    private func wordPill(for word: String, in words: [String]) -> some View {
        let isEditing = editingWord == word
        let pill = WordPill(
            word: word,
            isEditing: isEditing,
            isHighlighted: highlightedWord == word,
            isDropTargeted: dropTargetedWord == word,
            onStartEdit: {
                editingWord = word
            },
            onCommitEdit: { updated in
                editingWord = nil
                guard let index = words.firstIndex(of: word) else { return }
                let next = CleanupWords.replacingWord(at: index, with: updated, in: words)
                saveWords(next)
            },
            onCancelEdit: {
                editingWord = nil
            },
            onRemove: {
                if editingWord == word { editingWord = nil }
                saveWords(words.filter { $0 != word })
            }
        )

        if rendering || isEditing {
            pill
        } else {
            pill
                .draggable(word) {
                    WordPillDragPreview(word: word)
                }
                .dropDestination(for: String.self) { items, _ in
                    dropTargetedWord = nil
                    guard let dragged = items.first,
                          let source = words.firstIndex(of: dragged),
                          let destination = words.firstIndex(of: word),
                          source != destination
                    else { return false }
                    withAnimation(Theme.easeFast) {
                        saveWords(CleanupWords.movingWord(from: source, to: destination, in: words))
                    }
                    return true
                } isTargeted: { targeted in
                    if targeted {
                        dropTargetedWord = word
                    } else if dropTargetedWord == word {
                        dropTargetedWord = nil
                    }
                }
        }
    }

    /// Splits immediately on pasted newlines or typed/pasted commas so users
    /// can either type `word,` or paste a whole line-separated list.
    private func handleWordDraftChange(from oldValue: String, to newValue: String) {
        if newValue.contains(where: \.isNewline) {
            let text = newValue
            wordDraft = ""
            addWords(text)
            return
        }
        guard newValue.contains(",") else { return }
        let isPaste = abs(newValue.count - oldValue.count) > 1
        if isPaste {
            let text = newValue
            wordDraft = ""
            addWords(text)
        } else if let comma = newValue.lastIndex(of: ",") {
            let completed = String(newValue[..<comma])
            let remainder = String(newValue[newValue.index(after: comma)...])
            wordDraft = remainder.trimmingCharacters(in: .whitespaces)
            addWords(completed)
        }
    }

    private func commitWordDraft() {
        let raw = wordDraft
        guard !CleanupWords.normalizedEntry(raw).isEmpty else { return }
        wordDraft = ""
        addWords(raw)
    }

    private func addWords(_ raw: String) {
        let current = model.config.stringList("vocabulary")
        let result = CleanupWords.addingWords(raw, to: current)
        if result.words != current {
            withAnimation(Theme.easeFast) {
                saveWords(result.words)
            }
        }
        if let highlighted = result.highlighted {
            flashWord(highlighted)
        }
    }

    private func flashWord(_ word: String) {
        highlightWordTask?.cancel()
        withAnimation(Theme.easeFast) {
            highlightedWord = word
        }
        highlightWordTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.ease) {
                if highlightedWord == word { highlightedWord = nil }
            }
        }
    }

    private func saveWords(_ words: [String]) {
        let config = model.config
        guard words != config.stringList("vocabulary") else { return }
        if words.isEmpty {
            config.unset("vocabulary")
        } else {
            config.set("vocabulary", to: .array(words.map { .string($0) }))
        }
    }

    // MARK: - corrections section

    private func correctionsSection(table: [String: String], config: ConfigStore) -> some View {
        let entries = Self.sortedEntries(from: table)
        let canAdd =
            !CleanupWords.normalizedEntry(newHeard).isEmpty
            && !CleanupWords.normalizedEntry(newWritten).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                "Corrections",
                explicit: config.isExplicit("vocabulary_replacements"),
                count: entries.isEmpty
                    ? nil
                    : "\(entries.count) \(entries.count == 1 ? "correction" : "corrections")")

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("Heard as")
                        .padding(.leading, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: Self.arrowWidth, height: 1)
                    Text("Write as")
                        .padding(.leading, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: Self.actionWidth, height: 1)
                }
                .font(.brandSans(11.5))
                .foregroundStyle(Theme.fgMuted)

                HStack(spacing: 8) {
                    InlineField(
                        text: $newHeard,
                        prompt: "cube ernetes",
                        isFocused: correctionFocus == .newHeard
                    ) {
                        if CleanupWords.normalizedEntry(newWritten).isEmpty {
                            correctionFocus = .newWritten
                        } else {
                            commitNewCorrection(refocus: true)
                        }
                    }
                    .focused($correctionFocus, equals: .newHeard)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.fgFaint)
                        .frame(width: Self.arrowWidth)

                    InlineField(
                        text: $newWritten,
                        prompt: "Kubernetes",
                        isFocused: correctionFocus == .newWritten
                    ) {
                        if CleanupWords.normalizedEntry(newHeard).isEmpty {
                            correctionFocus = .newHeard
                        } else {
                            commitNewCorrection(refocus: true)
                        }
                    }
                    .focused($correctionFocus, equals: .newWritten)

                    Button {
                        commitNewCorrection(refocus: true)
                    } label: {
                        Text("Add")
                            .padding(.vertical, 1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SecondaryButtonStyle(size: .small))
                    .frame(width: Self.actionWidth)
                    .disabled(!canAdd)
                }
            }
            .onChange(of: correctionFocus) { oldFocus, newFocus in
                let leftComposer =
                    (oldFocus == .newHeard || oldFocus == .newWritten)
                    && newFocus != .newHeard && newFocus != .newWritten
                if leftComposer {
                    commitNewCorrection(refocus: false)
                }
                let leftEditor =
                    (oldFocus == .editHeard || oldFocus == .editWritten)
                    && newFocus != .editHeard && newFocus != .editWritten
                if leftEditor {
                    if cancellingCorrectionEdit {
                        cancellingCorrectionEdit = false
                    } else if editingCorrectionKey != nil {
                        commitEditedCorrection()
                    }
                }
            }

            if !entries.isEmpty {
                correctionList(entries)
                    .padding(.top, 2)
            }

            FieldNote("Corrections apply to every transcript, and both lists guide transcript cleanup.")
                .frame(maxWidth: 520, alignment: .leading)
        }
    }

    @ViewBuilder
    private func correctionList(_ entries: [CorrectionEntry]) -> some View {
        let stack = VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Rectangle()
                        .fill(Theme.divider)
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                }
                if editingCorrectionKey == entry.heard {
                    editingCorrectionRow
                } else {
                    CorrectionRuleRow(
                        heard: entry.heard,
                        written: entry.written,
                        arrowWidth: Self.arrowWidth,
                        actionWidth: Self.actionWidth,
                        isHighlighted: highlightedCorrectionKey == entry.heard,
                        onEdit: { startEditingCorrection(entry) },
                        onRemove: { removeCorrection(key: entry.heard) }
                    )
                }
            }
        }

        if !rendering && entries.count > Self.correctionsScrollThreshold {
            ScrollView {
                stack
                    .padding(.trailing, 6)
            }
            .frame(maxHeight: 300)
        } else {
            stack
        }
    }

    private var editingCorrectionRow: some View {
        let canSave =
            !CleanupWords.normalizedEntry(editHeard).isEmpty
            && !CleanupWords.normalizedEntry(editWritten).isEmpty

        return HStack(spacing: 8) {
            InlineField(
                text: $editHeard,
                prompt: "cube ernetes",
                isFocused: correctionFocus == .editHeard
            ) {
                commitEditedCorrection()
            }
            .focused($correctionFocus, equals: .editHeard)
            .onKeyPress(.escape) {
                cancelEditingCorrection()
                return .handled
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.fgFaint)
                .frame(width: Self.arrowWidth)

            InlineField(
                text: $editWritten,
                prompt: "Kubernetes",
                isFocused: correctionFocus == .editWritten
            ) {
                commitEditedCorrection()
            }
            .focused($correctionFocus, equals: .editWritten)
            .onKeyPress(.escape) {
                cancelEditingCorrection()
                return .handled
            }

            HStack(spacing: 4) {
                SmallRowIconButton(
                    symbol: "checkmark",
                    help: "Save correction",
                    tint: canSave ? Theme.amber : Theme.fgFaint
                ) {
                    commitEditedCorrection()
                }
                .disabled(!canSave)

                SmallRowIconButton(
                    symbol: "xmark",
                    help: "Cancel editing",
                    tint: Theme.fgMuted
                ) {
                    cancelEditingCorrection()
                }
            }
            .frame(width: Self.actionWidth, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }

    private func commitNewCorrection(refocus: Bool) {
        let table = model.config.stringMap("vocabulary_replacements")
        guard let result = CleanupWords.upsertingCorrection(
            heard: newHeard, written: newWritten, in: table)
        else { return }
        newHeard = ""
        newWritten = ""
        withAnimation(Theme.easeFast) {
            saveReplacements(result.table)
        }
        flashCorrection(result.key)
        if refocus {
            correctionFocus = .newHeard
        }
    }

    private func startEditingCorrection(_ entry: CorrectionEntry) {
        if let existing = editingCorrectionKey, existing != entry.heard {
            commitEditedCorrection()
        }
        cancellingCorrectionEdit = false
        editingCorrectionKey = entry.heard
        editHeard = entry.heard
        editWritten = entry.written
        Task { @MainActor in
            if editingCorrectionKey == entry.heard {
                correctionFocus = .editHeard
            }
        }
    }

    private func commitEditedCorrection() {
        guard let oldKey = editingCorrectionKey else { return }
        let table = model.config.stringMap("vocabulary_replacements")
        editingCorrectionKey = nil
        if let result = CleanupWords.updatingCorrection(
            oldKey: oldKey, heard: editHeard, written: editWritten, in: table)
        {
            if result.table != table {
                withAnimation(Theme.easeFast) {
                    saveReplacements(result.table)
                }
                flashCorrection(result.key)
            }
        }
        editHeard = ""
        editWritten = ""
    }

    private func cancelEditingCorrection() {
        cancellingCorrectionEdit = true
        editingCorrectionKey = nil
        editHeard = ""
        editWritten = ""
        correctionFocus = nil
    }

    private func removeCorrection(key: String) {
        if editingCorrectionKey == key {
            cancelEditingCorrection()
        }
        let table = model.config.stringMap("vocabulary_replacements")
        withAnimation(Theme.easeFast) {
            saveReplacements(CleanupWords.removingCorrection(key: key, from: table))
        }
    }

    private func flashCorrection(_ key: String) {
        highlightCorrectionTask?.cancel()
        withAnimation(Theme.easeFast) {
            highlightedCorrectionKey = key
        }
        highlightCorrectionTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.ease) {
                if highlightedCorrectionKey == key { highlightedCorrectionKey = nil }
            }
        }
    }

    private func saveReplacements(_ table: [String: String]) {
        let config = model.config
        guard table != config.stringMap("vocabulary_replacements") else { return }
        if table.isEmpty {
            config.unset("vocabulary_replacements")
        } else {
            config.set("vocabulary_replacements", to: .object(table.mapValues { .string($0) }))
        }
    }

    private static func sortedEntries(from table: [String: String]) -> [CorrectionEntry] {
        table
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { CorrectionEntry(heard: $0.key, written: $0.value) }
    }

    // MARK: - shared header

    private func sectionHeader(_ title: String, explicit: Bool, count: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.brandSans(12.5, .medium))
                    .foregroundStyle(Theme.fg)
                if explicit {
                    Circle()
                        .fill(Theme.amber)
                        .frame(width: 4, height: 4)
                        .help("Set explicitly in the config file")
                }
            }
            Spacer()
            if let count {
                Text(count)
                    .font(.brandSans(11.5))
                    .foregroundStyle(Theme.fgMuted)
                    .monospacedDigit()
            }
        }
    }
}

// MARK: - word pill

private struct WordPill: View {
    let word: String
    let isEditing: Bool
    let isHighlighted: Bool
    let isDropTargeted: Bool
    let onStartEdit: () -> Void
    let onCommitEdit: (String) -> Void
    let onCancelEdit: () -> Void
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false
    @State private var hoveringRemove = false
    @State private var draft = ""
    @State private var cancelled = false
    @FocusState private var editFocused: Bool

    private var emphasized: Bool { isEditing || isHighlighted || isDropTargeted }

    private var fillColor: Color {
        if emphasized {
            return Theme.amber.opacity(colorScheme == .dark ? 0.14 : 0.12)
        }
        if hovering {
            return colorScheme == .dark ? Theme.divider : Theme.divider.opacity(0.68)
        }
        return colorScheme == .dark ? Theme.divider.opacity(0.75) : Theme.bgSubtle
    }

    private var borderColor: Color {
        if emphasized {
            return Theme.amber.opacity(0.75)
        }
        if hovering {
            return Theme.fgFaint
        }
        return Theme.cardBorder.opacity(colorScheme == .dark ? 0.9 : 0.8)
    }

    var body: some View {
        Group {
            if isEditing {
                editingBody
            } else {
                displayBody
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .animation(Theme.easeFast, value: hovering)
        .animation(Theme.easeFast, value: emphasized)
    }

    private var displayBody: some View {
        HStack(spacing: 3) {
            Button(action: onStartEdit) {
                Text(word)
                    .font(.brandSans(12.5))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 9)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to edit, drag to reorder")

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(hoveringRemove ? Theme.fg : Theme.fgMuted)
                    .frame(width: 18, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                            .fill(hoveringRemove ? Theme.cardBorder.opacity(0.55) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .pointingCursor(hovering: $hoveringRemove)
            .accessibilityLabel("Remove \(word)")
            .help("Remove \(word)")
        }
        .pointingCursor(hovering: $hovering)
    }

    private var editingBody: some View {
        // Hidden sizer keeps the inline editor snug to what's being typed.
        Text(draft.isEmpty ? " " : draft)
            .font(.brandSans(12.5))
            .opacity(0)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minWidth: 52, maxWidth: 220, alignment: .leading)
            .overlay(alignment: .leading) {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.brandSans(12.5))
                    .foregroundStyle(Theme.fg)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .focused($editFocused)
                    .onSubmit {
                        cancelled = false
                        onCommitEdit(draft)
                    }
                    .onKeyPress(.escape) {
                        cancelled = true
                        onCancelEdit()
                        return .handled
                    }
            }
            .fixedSize(horizontal: true, vertical: false)
            .onAppear {
                draft = word
                cancelled = false
                Task { @MainActor in
                    editFocused = true
                }
            }
            .onChange(of: editFocused) { _, focused in
                if !focused, !cancelled {
                    onCommitEdit(draft)
                }
            }
    }
}

/// Static pill shown under the cursor while dragging to reorder.
private struct WordPillDragPreview: View {
    let word: String

    var body: some View {
        Text(word)
            .font(.brandSans(12.5, .medium))
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                    .fill(Theme.bgElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                    .strokeBorder(Theme.amber.opacity(0.75), lineWidth: 1)
            )
    }
}

// MARK: - correction rule row

private struct CorrectionRuleRow: View {
    let heard: String
    let written: String
    let arrowWidth: CGFloat
    let actionWidth: CGFloat
    let isHighlighted: Bool
    let onEdit: () -> Void
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onEdit) {
                HStack(spacing: 8) {
                    Text(heard)
                        .font(.brandSans(12.5))
                        .foregroundStyle(Theme.fgMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.fgFaint)
                        .frame(width: arrowWidth)

                    Text(written)
                        .font(.brandSans(12.5, .medium))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to edit")

            HStack(spacing: 2) {
                SmallRowIconButton(
                    symbol: "pencil",
                    help: "Edit correction",
                    tint: Theme.fgMuted,
                    hoverTint: Theme.fg
                ) {
                    onEdit()
                }
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)

                SmallRowIconButton(
                    symbol: "xmark",
                    help: "Remove correction",
                    tint: hovering ? Theme.fgMuted : Theme.fgFaint,
                    hoverTint: Theme.fg
                ) {
                    onRemove()
                }
            }
            .frame(width: actionWidth, alignment: .trailing)
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                .fill(
                    isHighlighted
                        ? Theme.amber.opacity(0.11)
                        : (hovering ? Theme.bgSunken.opacity(0.45) : Color.clear))
        )
        .pointingCursor(hovering: $hovering)
        .animation(Theme.easeFast, value: hovering)
        .animation(Theme.ease, value: isHighlighted)
    }
}

private struct SmallRowIconButton: View {
    let symbol: String
    let help: String
    var tint: Color = Theme.fgMuted
    var hoverTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hovering ? (hoverTint ?? tint) : tint)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                        .fill(hovering ? Theme.divider.opacity(0.85) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingCursor(hovering: $hovering)
        .animation(Theme.easeFast, value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - inline text field (pane chrome, offscreen-safe)

private struct InlineField: View {
    @Binding var text: String
    let prompt: String
    let isFocused: Bool
    let onSubmit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.screenRendering) private var rendering

    private var promptColor: Color {
        Theme.fgMuted.opacity(colorScheme == .dark ? 0.72 : 0.8)
    }

    var body: some View {
        Group {
            if rendering {
                Text(text.isEmpty ? prompt : text)
                    .font(.brandSans(12.5))
                    .foregroundStyle(text.isEmpty ? promptColor : Theme.fg)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(
                    "", text: $text,
                    prompt: Text(prompt).font(.brandSans(12.5)).foregroundStyle(promptColor)
                )
                .textFieldStyle(.plain)
                .font(.brandSans(12.5))
                .foregroundStyle(Theme.fg)
                .onSubmit(onSubmit)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                .fill(Theme.bgSunken.opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                .strokeBorder(
                    isFocused ? Theme.amber.opacity(0.55) : Theme.divider, lineWidth: 1)
        )
        .animation(Theme.easeFast, value: isFocused)
    }
}

// MARK: - wrapping flow layout

/// Left-to-right wrapping layout for variable-width pills. Vertically centers
/// items within each row and clamps any overly long pill to the container width.
struct FlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    private struct Row {
        var range: Range<Int>
        var sizes: [CGSize]
        var width: CGFloat
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = layoutRows(subviews: subviews, maxWidth: maxWidth)
        guard !rows.isEmpty else { return .zero }
        let height =
            rows.reduce(CGFloat(0)) { $0 + $1.height }
            + CGFloat(rows.count - 1) * verticalSpacing
        let maxRowWidth = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? maxRowWidth, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let rows = layoutRows(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for (offset, index) in row.range.enumerated() {
                let size = row.sizes[offset]
                let itemY = y + (row.height - size.height) / 2
                subviews[index].place(
                    at: CGPoint(x: x, y: itemY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private func layoutRows(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        guard !subviews.isEmpty else { return [] }
        let itemProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var rows: [Row] = []
        var rowStart = 0
        var rowSizes: [CGSize] = []
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0

        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(itemProposal)
            if maxWidth.isFinite {
                size.width = min(size.width, maxWidth)
            }
            let nextWidth = rowSizes.isEmpty ? size.width : rowWidth + horizontalSpacing + size.width
            if !rowSizes.isEmpty, nextWidth > maxWidth {
                rows.append(
                    Row(range: rowStart..<index, sizes: rowSizes, width: rowWidth, height: rowHeight))
                rowStart = index
                rowSizes = [size]
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowSizes.append(size)
                rowWidth = nextWidth
                rowHeight = max(rowHeight, size.height)
            }
        }
        if !rowSizes.isEmpty {
            rows.append(
                Row(
                    range: rowStart..<subviews.count, sizes: rowSizes, width: rowWidth,
                    height: rowHeight))
        }
        return rows
    }
}
