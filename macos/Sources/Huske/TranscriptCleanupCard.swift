import HuskeKit
import SwiftUI

/// Transcript cleanup: which language model polishes finished transcripts,
/// and everything that choice needs (a model, an endpoint, an API key,
/// consent before text leaves the Mac). The engine owns all of it (ADR 0006):
/// config goes through `huske config`, the rest through `huske llm`, and the
/// status row repeats the engine's own words.
struct TranscriptCleanupSections: View {
    @Environment(AppModel.self) private var model
    /// The API key being typed. Lives only here, is handed to the engine on
    /// stdin, and is cleared the moment it is sent or the provider changes.
    @State private var keyDraft = ""
    @State private var replacingKey = false

    static let onThisMac: [(String, String)] = [
        ("apple", "Apple Intelligence"),
        ("mlx", "Built-in model (Qwen, downloads once)"),
        ("ollama", "Ollama"),
        ("openai_compatible", "OpenAI-compatible server (LM Studio and others)"),
    ]
    static let offThisMac: [(String, String)] = [
        ("openai", "OpenAI"),
        ("anthropic", "Anthropic"),
        ("openrouter", "OpenRouter"),
    ]
    /// Providers that take a key when the engine has not said yet.
    private static let keyProviders: Set<String> = [
        "openai", "anthropic", "openrouter", "openai_compatible",
    ]

    /// "With …" in the switch's line.
    private static func withPhrase(_ backend: String) -> String {
        switch backend {
        case "apple": return "Apple Intelligence"
        case "mlx": return "the built-in model"
        case "ollama": return "Ollama"
        case "openai_compatible": return "your OpenAI-compatible server"
        default: return (onThisMac + offThisMac).first { $0.0 == backend }?.1 ?? backend
        }
    }

    var body: some View {
        let config = model.config
        let cleanup = model.cleanup
        let backend = config.string("distill_backend", default: "mlx")
        // A status about another provider (the one just switched away from)
        // describes nothing on screen.
        let status = cleanup.status.flatMap { $0.backend == backend ? $0 : nil }
        // Off, everything cleanup needs stays in view with its values, dimmed
        // and out of reach; the switch is the way back.
        let on = config.bool("distill_enabled")
        Section {
            ConfigToggle(
                key: "distill_enabled",
                title: "Clean up transcripts",
                detail: "Fixes punctuation, misheard words and your dictionary's spellings with "
                    + "\(Self.withPhrase(backend)). The original is always kept.")
            Group {
                providerPicker(backend)
                CleanupStatusLine(
                    status: status,
                    error: status == nil ? cleanup.statusError : nil,
                    checking: cleanup.checking
                ) {
                    Task { await cleanup.refreshStatus(binary: model.binaryURL) }
                }
                // Setup order: where the server is, the key that opens it, then
                // which of its models (the list needs the key).
                if LLMProviderInfo.endpointProviders.contains(backend) {
                    endpointRow(backend, status)
                }
                if takesKey(backend, status) {
                    keyRow(backend, status)
                }
                if backend != "apple" {
                    modelRow(backend, status)
                }
                if let status, status.leavesMac, let host = status.host {
                    consentRow(status, host: host)
                }
            }
            .disabled(!on)
        } header: {
            Text("Cleanup")
        }

        Section {
            instructionsRow
            tryIt(status)
        }
        .disabled(!on)
    }

    /// Refresh the engine's status whenever its answer may have changed. The
    /// ids read the *saved* config, not optimistic values, so a check never
    /// races the write it is meant to follow. Run by the page (a Form row
    /// comes and goes as it scrolls).
    static func statusTrigger(_ model: AppModel) -> String {
        ["distill_backend", "distill_model", "distill_endpoint", "distill_cloud_consent", "language"]
            .map { model.config.snapshot?.string($0) ?? "" }
            .joined(separator: "|")
    }

    /// Ask the provider for its models again when the provider, its server
    /// or its key changes.
    static func modelsTrigger(_ model: AppModel) -> String {
        let backend = model.config.string("distill_backend", default: "mlx")
        let endpoint = model.config.snapshot?.string("distill_endpoint") ?? ""
        return "\(backend)|\(endpoint)|\(model.cleanup.status?.keys[backend] ?? false)"
    }

    // MARK: provider

    private func providerPicker(_ backend: String) -> some View {
        Picker(
            selection: Binding(
                get: { backend },
                set: { choose($0, replacing: backend) }
            )
        ) {
            Section("On this Mac") {
                ForEach(Self.onThisMac, id: \.0) { Text($0.1).tag($0.0) }
            }
            Section("Sends transcript text off this Mac") {
                ForEach(Self.offThisMac, id: \.0) { Text($0.1).tag($0.0) }
            }
        } label: {
            SettingTitle("Runs on", explicit: model.config.isExplicit("distill_backend"))
        }
        .pickerStyle(.menu)
    }

    /// A new provider starts from its own defaults: the old model id and
    /// endpoint mean nothing to it (an Ollama tag is not an OpenAI model).
    private func choose(_ provider: String, replacing current: String) {
        guard provider != current else { return }
        keyDraft = ""
        replacingKey = false
        model.cleanup.providerChanged()
        model.config.apply([
            .unset("distill_model"),
            .unset("distill_endpoint"),
            .set("distill_backend", .string(provider)),
        ])
    }

    // MARK: model

    private func modelRow(_ backend: String, _ status: LLMStatus?) -> some View {
        let config = model.config
        let cleanup = model.cleanup
        let provider = status?.provider(named: backend)
        let list = cleanup.modelsBackend == backend ? cleanup.models : nil
        let defaultTitle: String
        if backend == "openai_compatible" {
            defaultTitle = "First model the server lists"
        } else if let fallback = provider?.defaultModel {
            defaultTitle = "\(fallback) (default)"
        } else {
            defaultTitle = "Choose a model"
        }
        var options: [(String, String)] = [("", defaultTitle)]
        var seen: Set<String> = [""]
        for id in list?.models ?? [] where id != provider?.defaultModel && !seen.contains(id) {
            seen.insert(id)
            options.append((id, id))
        }
        var note: String?
        var noteIsError = false
        if list == nil, cleanup.loadingModels {
            note = "Asking for the list of models…"
        } else if let error = list?.error, status?.reason != "needs_key" {
            note = CleanupWords.sentence(error)
            noteIsError = true
        }
        return CuratedPicker(
            title: "Model",
            explicit: config.isExplicit("distill_model"),
            options: options,
            value: config.string("distill_model"),
            customTitle: "Model id",
            customPrompt: backend == "openai_compatible" ? "First model the server lists" : "Model id",
            detail: note,
            detailColor: noteIsError ? Theme.err : nil,
            accessory: AnyView(
                IconButton(symbol: "arrow.clockwise", help: "Ask again which models are available") {
                    Task { await cleanup.refreshModels(binary: model.binaryURL, backend: backend) }
                }
                .disabled(cleanup.loadingModels)
            )
        ) { value in
            if value.isEmpty {
                config.unset("distill_model")
            } else {
                config.set("distill_model", to: .string(value))
            }
        }
    }

    // MARK: endpoint

    private func endpointRow(_ backend: String, _ status: LLMStatus?) -> some View {
        let config = model.config
        let fallback =
            status?.provider(named: backend)?.defaultEndpoint
            ?? (backend == "ollama" ? "http://127.0.0.1:11434" : "http://127.0.0.1:1234/v1")
        return CommittingTextField(
            title: "Endpoint",
            explicit: config.isExplicit("distill_endpoint"),
            value: config.string("distill_endpoint"),
            prompt: fallback,
            monospaced: true
        ) { value in
            if value.isEmpty {
                config.unset("distill_endpoint")
            } else {
                config.set("distill_endpoint", to: .string(value))
            }
        }
    }

    // MARK: key

    private func takesKey(_ backend: String, _ status: LLMStatus?) -> Bool {
        if let status, !status.keys.isEmpty { return status.keys[backend] != nil }
        return Self.keyProviders.contains(backend)
    }

    private func keyRow(_ backend: String, _ status: LLMStatus?) -> some View {
        let cleanup = model.cleanup
        let optional = !(status?.provider(named: backend)?.needsKey ?? (backend != "openai_compatible"))
        let saved = status?.keys[backend] ?? false
        let label = status?.label ?? backend
        let showsField = !saved || replacingKey
        let empty = keyDraft.trimmingCharacters(in: .whitespaces).isEmpty
        return LabeledContent {
            if showsField {
                HStack(spacing: 8) {
                    KeyField(text: $keyDraft, prompt: "Paste your \(label) key") {
                        saveKey(backend)
                    }
                    .frame(width: 190)
                    if replacingKey {
                        Button("Cancel") {
                            replacingKey = false
                            keyDraft = ""
                        }
                    }
                    if optional {
                        Button("Save") { saveKey(backend) }
                            .disabled(empty || cleanup.keyBusy)
                    } else {
                        Button("Save") { saveKey(backend) }
                            .buttonStyle(.borderedProminent)
                            .disabled(empty || cleanup.keyBusy)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Button("Replace") { replacingKey = true }
                    Button("Remove") {
                        Task { await cleanup.removeKey(binary: model.binaryURL, provider: backend) }
                    }
                    .disabled(cleanup.keyBusy)
                }
            }
        } label: {
            Text(optional ? "API key (optional)" : "API key")
                .dimsWhenDisabled()
            Group {
                if !showsField {
                    Text("Saved in your Keychain.")
                } else if optional {
                    Text("Only if your server asks for one.")
                } else {
                    Text("Kept in your Keychain, never in the settings file.")
                }
            }
            .dimsWhenDisabled()
            if let error = cleanup.keyError {
                SettingDetail(CleanupWords.sentence(error), color: Theme.err)
            }
        }
        .onChange(of: backend) {
            keyDraft = ""
            replacingKey = false
        }
        .onDisappear { keyDraft = "" }
    }

    private func saveKey(_ backend: String) {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        keyDraft = ""
        guard !key.isEmpty else { return }
        Task {
            if await model.cleanup.saveKey(binary: model.binaryURL, provider: backend, key: key) {
                replacingKey = false
            }
        }
    }

    // MARK: consent

    private func consentRow(_ status: LLMStatus, host: String) -> some View {
        let cleanup = model.cleanup
        let busy = cleanup.consentBusy || model.config.pendingWrites > 0
        // Prominent only once the key is in: one primary action at a time.
        let primary = !status.keyRequired || status.keyPresent
        return LabeledContent {
            if status.consent {
                Button("Stop Sending") { setConsent(false) }
                    .disabled(busy)
            } else if primary {
                Button("Allow") { setConsent(true) }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
            } else {
                Button("Allow") { setConsent(true) }
                    .disabled(busy)
            }
        } label: {
            SettingTitle("Privacy", explicit: model.config.isExplicit("distill_cloud_consent"))
            Group {
                if status.consent {
                    Text("Allowed to send transcript text to \(host). Audio never leaves this Mac.")
                } else {
                    Text(
                        "Cleanup with \(status.label) sends the text of every transcript to \(host). "
                            + "Audio never leaves this Mac. Until you allow it, transcripts stay raw.")
                }
            }
            .dimsWhenDisabled()
            if let error = cleanup.consentError {
                SettingDetail(CleanupWords.sentence(error), color: Theme.err)
            }
        }
    }

    private func setConsent(_ allowed: Bool) {
        Task {
            await model.cleanup.setCloudConsent(allowed, binary: model.binaryURL, config: model.config)
        }
    }

    // MARK: instructions and a sample

    private var instructionsRow: some View {
        let config = model.config
        return VStack(alignment: .leading, spacing: 8) {
            SettingTitle("Extra instructions", explicit: config.isExplicit("distill_instructions"))
            CommittingTextEditor(
                value: config.string("distill_instructions"),
                placeholder: "Optional. For example: Remove filler words.",
                minHeight: 52,
                maxHeight: 160
            ) { text in
                if text.isEmpty {
                    config.unset("distill_instructions")
                } else {
                    config.set("distill_instructions", to: .string(text))
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func tryIt(_ status: LLMStatus?) -> some View {
        let cleanup = model.cleanup
        LabeledContent {
            HStack(spacing: 8) {
                if cleanup.testing {
                    ProgressView().controlSize(.small)
                }
                Button("Try It") {
                    Task { await cleanup.runTest(binary: model.binaryURL) }
                }
                .disabled(cleanup.testing || model.config.pendingWrites > 0 || status?.ready != true)
            }
        } label: {
            Text("Try cleanup")
                .dimsWhenDisabled()
            Text(
                cleanup.testing
                    ? "Cleaning up a short sample…"
                    : "On two made-up lines, nothing from your transcripts.")
                .dimsWhenDisabled()
        }
        if let test = cleanup.test {
            CleanupSampleView(result: test)
                .padding(.vertical, 4)
        }
        if let error = cleanup.testError {
            SettingsNoticeRow(
                kind: .error,
                text: "Couldn't clean up the sample. \(CleanupWords.sentence(error))")
        }
    }
}

// MARK: - pieces

/// The provider's state in the quiet-instrument language: one glyph and the
/// engine's own sentence. Ready needs no colour. A step the rows below take
/// care of (key, consent, model) is plain ink beside a hairline ring; one to
/// take elsewhere (System Settings) is warn-coloured; a failure is
/// err-coloured with its way out underneath.
struct CleanupStatusLine: View {
    let status: LLMStatus?
    let error: String?
    let checking: Bool
    let recheck: () -> Void

    var body: some View {
        if let status {
            if status.ready {
                line(.done, status.detail, Theme.ink2, hint: nil, offerRecheck: false)
            } else {
                let appleDown = status.backend == "apple" && status.apple?.available == false
                let detail = appleDown ? (status.apple?.detail ?? status.detail) : status.detail
                let hint: String? =
                    appleDown
                    ? status.apple?.hint
                    : (LLMStatus.inlineReasons.contains(status.reason) ? nil : status.hint)
                let inline = LLMStatus.inlineReasons.contains(status.reason)
                line(
                    status.awaitingSetup ? .waiting : .failed,
                    detail,
                    inline ? Theme.ink : (status.awaitingSetup ? Theme.warn : Theme.err),
                    hint: hint,
                    offerRecheck: !inline)
            }
        } else if let error {
            line(.failed, error, Theme.err, hint: nil, offerRecheck: true)
        } else {
            line(.progress(nil), "Checking…", Theme.ink2, hint: nil, offerRecheck: false)
        }
    }

    private func line(
        _ kind: StateRing.Kind, _ text: String, _ color: Color, hint: String?, offerRecheck: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            StateRing(kind: kind, size: 10)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                .dimsWhenDisabled()
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: CleanupWords.sentence(text))
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
                    .dimsWhenDisabled()
                if let hint, !hint.isEmpty {
                    FieldNote(hint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if offerRecheck {
                Button(checking ? "Checking…" : "Check Again", action: recheck)
                    .disabled(checking)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// The test's before/after pairs, set like a transcript: what was said in
/// the reading face, the margin words in sans, the duration in figures.
struct CleanupSampleView: View {
    let result: LLMTestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(result.pairs.enumerated()), id: \.offset) { _, pair in
                VStack(alignment: .leading, spacing: 4) {
                    sampleLine("Before", pair.before, Theme.ink2)
                    sampleLine("After", pair.after, Theme.ink)
                }
            }
            summary
                .padding(.leading, Self.margin + 12)
        }
        .dimsWhenDisabled()
    }

    private static let margin: CGFloat = 40

    private func sampleLine(_ label: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.ui(11, .medium))
                .foregroundStyle(Theme.ink3)
                .frame(width: Self.margin, alignment: .trailing)
            Text(text)
                .font(.reading(13.5))
                .foregroundStyle(color)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var summary: Text {
        let lines = result.input.count
        var words = "Changed \(result.changed) of \(lines) line\(lines == 1 ? "" : "s")"
        if result.keptRaw > 0 {
            words += ", kept \(result.keptRaw) as heard"
        }
        let sans = Text(words + (result.seconds == nil ? "" : " in "))
            .font(.ui(11.5))
        guard let seconds = result.seconds else { return sans.foregroundColor(Theme.ink2) }
        let figures = Text(CleanupWords.seconds(seconds)).font(.figures(11.5))
        return Text("\(sans)\(figures)").foregroundColor(Theme.ink2)
    }
}

/// Secure entry for an API key in the system's field. Never echoes the key;
/// under the offscreen renderer it draws only its prompt.
struct KeyField: View {
    @Binding var text: String
    let prompt: String
    let onSubmit: () -> Void

    @Environment(\.screenRendering) private var rendering

    var body: some View {
        if rendering {
            Text(prompt)
                .foregroundStyle(Theme.ink3)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dimsWhenDisabled()
        } else {
            SecureField("", text: $text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .onSubmit(onSubmit)
                .accessibilityLabel(prompt)
        }
    }
}
