import HuskeKit
import SwiftUI

/// Engine configuration, as two Settings tabs: Recording (what Huske hears
/// and keeps) and Transcription (how speech becomes text). Every write goes
/// through `huske config set`, so values are validated by the engine itself;
/// changes apply to the *next* session (the running one keeps its frozen
/// config).
struct ConfigView: View {
    enum Scope {
        case recording
        case transcription
    }

    @Environment(AppModel.self) private var model
    var scope: Scope = .recording

    var body: some View {
        let config = model.config
        SettingsForm {
            if model.capabilities != nil, model.capabilities?.configCLI != true, !model.isDemo {
                outdatedSection
            } else {
                notices
                if config.loadError == nil, config.snapshot != nil {
                    switch scope {
                    case .recording: recordingSections
                    case .transcription: transcriptionSections
                    }
                } else if config.loadError == nil, config.loading {
                    Section {
                        SettingsProgressRow(text: "Reading your settings…")
                    }
                }
            }
        }
        .task {
            if model.config.snapshot == nil, model.capabilities?.configCLI == true {
                await model.config.reload(binary: model.binaryURL)
            }
            model.refreshDevices()
            await model.cleanup.loadLanguagesIfNeeded(
                binary: model.binaryURL, supported: model.capabilities?.languagesCLI == true)
        }
        .onChange(of: config.snapshot?.string("output_root")) {
            model.syncTranscriptRoot()
        }
        // Ask again whenever the saved choice (or the language it is judged
        // against) changes: after a write, a Reload, or a choice in the sheet.
        .task(id: modelsTrigger) {
            guard scope == .transcription, hasModelsCLI else { return }
            await model.models.refresh(binary: model.binaryURL)
        }
        // Transcript cleanup's status and model list, run by the page so a
        // row scrolling out of view never cancels or repeats them.
        .task(id: TranscriptCleanupSections.statusTrigger(model)) {
            guard scope == .transcription, hasCleanupCLI else { return }
            await model.cleanup.refreshStatus(binary: model.binaryURL)
        }
        .task(id: TranscriptCleanupSections.modelsTrigger(model)) {
            let backend = model.config.string("distill_backend", default: "mlx")
            guard scope == .transcription, hasCleanupCLI, backend != "apple" else { return }
            await model.cleanup.refreshModels(binary: model.binaryURL, backend: backend)
        }
        .sheet(
            isPresented: Binding(
                get: { scope == .transcription && model.models.pickerVisible },
                set: { model.models.pickerVisible = $0 })
        ) {
            ModelPickerSheet()
                .environment(model)
                .frame(height: 560)
        }
    }

    /// The engine speaks `huske llm` (provider choice, keys, consent) and
    /// knows the dictionary keys that came with it.
    private var hasCleanupCLI: Bool { model.capabilities?.llmCLI == true }

    /// The engine has a model catalog (`huske models`): one Model row and a
    /// picker sheet replace the engine and per-engine model pickers.
    private var hasModelsCLI: Bool { model.capabilities?.modelsCLI == true }

    // MARK: notices

    private var outdatedSection: some View {
        Section {
            SettingsNoticeRow(
                kind: .warning,
                text: "huske \(model.binaryVersion ?? "?") has no `config` command, so settings "
                    + "can't be changed here. Upgrade the engine with `uv tool upgrade huske` "
                    + "or `brew upgrade huske`, or edit `~/.config/huske/config.toml` by hand.",
                actionTitle: "Open config.toml"
            ) {
                let path = NSString(string: "~/.config/huske/config.toml").expandingTildeInPath
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        } header: {
            Text("These settings need a newer engine")
        }
    }

    @ViewBuilder
    private var notices: some View {
        let config = model.config
        if model.session.isBusy || config.writeError != nil || config.loadError != nil {
            Section {
                if model.session.isBusy {
                    SettingsNoticeRow(
                        kind: .info,
                        text: "A recording is running. Changes apply when the next one starts.")
                }
                if let error = config.writeError {
                    SettingsNoticeRow(kind: .error, text: error, actionTitle: "Dismiss") {
                        config.clearWriteError()
                    }
                }
                if let error = config.loadError {
                    SettingsNoticeRow(kind: .error, text: error, actionTitle: "Try Again") {
                        Task { await config.reload(binary: model.binaryURL) }
                    }
                }
            }
        }
    }

    // MARK: - Recording

    @ViewBuilder
    private var recordingSections: some View {
        sourcesSection
        // Engines that know speaker names (ADR 0015).
        if model.config.snapshot?.effective["call_names"] != nil {
            CallNamesSection()
        }
        silenceSection
        storageSection
        extrasSection
        recordingAdvancedSection
    }

    private var systemAudioOn: Bool {
        model.config.string("system_audio_backend", default: "auto") != "off"
    }

    private var sourcesSection: some View {
        let config = model.config
        let echoOn = config.bool("echo_cancel", default: true)
        return Section {
            microphonePicker
            Toggle(
                isOn: Binding(
                    get: { systemAudioOn },
                    set: { on in
                        if on {
                            config.unset("system_audio_backend")
                        } else {
                            config.set("system_audio_backend", to: .string("off"))
                        }
                    })
            ) {
                SettingTitle(
                    "Record what your Mac plays", explicit: config.isExplicit("system_audio_backend"))
                SettingDetail(
                    echoOn && systemAudioOn
                        ? "Calls and videos, with echo removed from the microphone."
                        : "Calls and videos.")
            }
            ConfigToggle(
                key: "echo_cancel", fallback: true,
                title: "Remove echo",
                detail: "Takes what your speakers play out of the microphone, so remote "
                    + "voices aren't written twice. Headphones don't need it.")
                .disabled(!systemAudioOn)
        } header: {
            Text("Sources")
        }
    }

    private var microphonePicker: some View {
        let config = model.config
        let configured = config.string("input_device")
        let names = model.devicesReport?.devices.map(\.name) ?? []
        return Picker(
            selection: Binding(
                get: { configured },
                set: { newValue in
                    if newValue.isEmpty {
                        config.unset("input_device")
                    } else {
                        config.set("input_device", to: .string(newValue))
                    }
                }
            )
        ) {
            Text("System default").tag("")
            if !names.isEmpty || !configured.isEmpty {
                Divider()
            }
            ForEach(names, id: \.self) { name in
                Text(name).tag(name)
            }
            // Saved but not plugged in (or not listed yet): show it by name
            // rather than an empty pop-up.
            if !configured.isEmpty, !names.contains(configured) {
                Text(configured).tag(configured)
            }
        } label: {
            SettingTitle("Microphone", explicit: config.isExplicit("input_device"))
            if let warning = model.devicesReport?.warning, !warning.isEmpty {
                SettingDetail(CleanupWords.sentence(warning), color: Theme.warn)
            }
        }
        .pickerStyle(.menu)
    }

    private var silenceSection: some View {
        let config = model.config
        return Section {
            ConfigToggle(
                key: "speech_gated", fallback: true,
                title: "Skip long silences",
                detail: "Quiet stretches aren't recorded, and a long pause ends the piece.")
            ConfigDurationPicker(
                key: "silence_split_seconds", fallback: 60,
                title: "Pause that ends a piece",
                unit: .seconds,
                presets: [5, 10, 30, 60, 120, 300, 600])
                .disabled(!config.bool("speech_gated", default: true))
            ConfigDurationPicker(
                key: "chunk_minutes", fallback: 15,
                title: "Longest piece",
                detail: "Long talks are transcribed in pieces of this length.",
                unit: .minutes,
                presets: [5, 10, 15, 20, 30, 45, 60])
        } header: {
            Text("Silence and length")
        }
    }

    private var storageSection: some View {
        let config = model.config
        return Section {
            PathRow(
                title: "Transcripts",
                explicit: config.isExplicit("output_root"),
                path: config.string("output_root")
            ) { config.set("output_root", to: .string($0)) }
            PathRow(
                title: "Audio waiting to be transcribed",
                explicit: config.isExplicit("audio_root"),
                path: config.string("audio_root")
            ) { config.set("audio_root", to: .string($0)) }
            ConfigToggle(
                key: "keep_audio",
                title: "Keep the audio",
                detail: "A compressed copy of each piece stays next to its transcript.")
            ConfigPicker(
                key: "keep_audio_format", fallback: "opus",
                title: "Audio format",
                options: [
                    ("opus", "Opus, smallest"),
                    ("flac", "FLAC, lossless"),
                    ("wav", "WAV, uncompressed"),
                ])
                .disabled(!config.bool("keep_audio"))
        } header: {
            Text("Storage")
        }
    }

    private var extrasSection: some View {
        let config = model.config
        return Section {
            ConfigToggle(
                key: "screenshots_enabled",
                title: "Take screenshots",
                detail: "Every display, on an interval, kept with the transcript.")
            ConfigDurationPicker(
                key: "screenshots_interval_seconds", fallback: 60,
                title: "Every",
                unit: .seconds,
                presets: [10, 15, 30, 60, 120, 300, 600])
                .disabled(!config.bool("screenshots_enabled"))
            ConfigToggle(
                key: "menu_bar_enabled", fallback: true,
                title: "Menu bar icon for terminal recordings",
                detail: "Shown while `huske run` records in a terminal. This app has its own.")
        } header: {
            Text("Extras")
        }
    }

    private var recordingAdvancedSection: some View {
        Section {
            // Hidden rather than dimmed: this is the switch's own key, and
            // while the switch is off its value is "off", not a capture way.
            if systemAudioOn {
                ConfigPicker(
                    key: "system_audio_backend", fallback: "auto",
                    title: "Capture your Mac's audio with",
                    detail: "Automatic uses the Core Audio tap when it's available.",
                    options: [
                        ("auto", "Automatic"),
                        ("tap", "Core Audio tap"),
                        ("sck", "ScreenCaptureKit"),
                    ])
            }
            // Both only mean something with your Mac's audio in the
            // recording: one clock for two streams, copies of what it played.
            Group {
                ConfigToggle(
                    key: "capture_sync", fallback: true,
                    title: "Record both on one clock",
                    detail: "Keeps the microphone and your Mac's audio in step for echo removal. "
                        + "Falls back to separate streams if a microphone can't join.")
                ConfigPicker(
                    key: "echo_dedup", fallback: "drop",
                    title: "Lines heard twice",
                    detail: "When the microphone also caught what your Mac played.",
                    options: [
                        ("drop", "Remove the copy"),
                        ("annotate", "Keep, marked as echo"),
                        ("off", "Keep both"),
                    ])
            }
            .disabled(!systemAudioOn)
        } header: {
            Text("Advanced")
        }
    }

    // MARK: - Transcription

    @ViewBuilder
    private var transcriptionSections: some View {
        modelSection
        if hasCleanupCLI {
            TranscriptCleanupSections()
            DictionarySections()
        } else {
            legacyCleanupSection
        }
    }

    private var modelSection: some View {
        let config = model.config
        return Section {
            if hasModelsCLI {
                modelRow
            } else {
                legacyModelPickers
            }
            CuratedPicker(
                title: "Language",
                explicit: config.isExplicit("language"),
                options: [
                    ("", "Detect automatically"),
                    ("en", "English"),
                    ("pt", "Portuguese"),
                    ("es", "Spanish"),
                    ("de", "German"),
                    ("fr", "French"),
                    ("it", "Italian"),
                    ("ja", "Japanese"),
                    ("zh", "Chinese"),
                ],
                value: config.string("language"),
                customTitle: "Language code",
                customPrompt: "ISO 639-1, like nl",
                detail: languageNote
            ) { newValue in
                if newValue.isEmpty {
                    config.unset("language")
                } else {
                    config.set("language", to: .string(newValue))
                }
            }
            if hasModelsCLI, model.models.current?.family == "cohere" {
                ConfigPicker(
                    key: "cohere_transcript_mode", fallback: "clean",
                    title: "Style",
                    detail: config.string("cohere_transcript_mode", default: "clean") == "verbatim"
                        ? "Keeps speech as it was spoken."
                        : "Leaves out fillers and repetitions.",
                    options: [
                        ("clean", "Clean"),
                        ("verbatim", "Verbatim"),
                    ])
            }
            ConfigToggle(
                key: "whisper_idle_unload", fallback: true,
                title: "Unload the model when idle",
                detail: "After two idle minutes, so macOS can take its memory back.")
        } header: {
            Text("Speech to text")
        }
    }

    private var modelsTrigger: String {
        let saved = model.config.snapshot
        return [hasModelsCLI ? "1" : "0"]
            + ["asr_model", "asr_engine", "parakeet_model", "model", "language"]
            .map { saved?.string($0) ?? "" }
            .joined(separator: "|")
    }

    /// What the Language setting does, from the model in use; the
    /// engine-name wording when the catalog isn't known.
    private var languageNote: String? {
        let config = model.config
        if hasModelsCLI, let current = model.models.current {
            let code = config.string("language")
            return ModelWords.languageNote(
                model: current,
                code: code,
                names: model.cleanup.languages,
                lockingChoice: model.models.catalog?.languageLockingChoice(for: code))
        }
        guard hasCleanupCLI else { return nil }
        return CleanupWords.languageNote(
            engine: config.string("asr_engine", default: "parakeet"),
            code: config.string("language"),
            languages: model.cleanup.languages)
    }

    /// The model in use: its facts under the title, its name and the way to
    /// change it on the right.
    private var modelRow: some View {
        let config = model.config
        let store = model.models
        let explicit = ["asr_model", "asr_engine", "parakeet_model", "model"]
            .contains { config.isExplicit($0) }
        return LabeledContent {
            if let current = store.current {
                HStack(spacing: 10) {
                    Text(current.name)
                        .lineLimit(1)
                        .help(current.summary.isEmpty ? current.repo : current.summary)
                    Button("Change…") { store.pickerVisible = true }
                }
            } else if store.loadError != nil {
                Button("Try Again") {
                    Task { await store.refresh(binary: model.binaryURL) }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        } label: {
            SettingTitle("Model", explicit: explicit)
            if let current = store.current {
                if let download = store.downloads[current.id] {
                    Text(
                        download.fraction.map { "Downloading, \(Int(($0 * 100).rounded(.down)))%" }
                            ?? "Downloading…"
                    )
                    .monospacedDigit()
                } else if !current.inCatalog, current.summary.isEmpty {
                    Text(current.repo)
                        .font(.code(11))
                        .textSelection(.enabled)
                } else {
                    Text(ModelWords.cardFacts(current, names: model.cleanup.languages))
                }
            } else if let error = store.loadError {
                SettingDetail(
                    "Couldn't list the models. \(CleanupWords.sentence(error))", color: Theme.err)
            } else {
                Text("Looking up the model…")
            }
        }
    }

    /// Engines before `huske models`: pick the runtime, then its model.
    @ViewBuilder
    private var legacyModelPickers: some View {
        let config = model.config
        ConfigPicker(
            key: "asr_engine", fallback: "parakeet",
            title: "Engine",
            options: [
                ("parakeet", "Parakeet, robust to silence"),
                ("whisper", "Whisper (legacy)"),
            ])
        if config.string("asr_engine", default: "parakeet") == "whisper" {
            ConfigPicker(
                key: "model", fallback: "base",
                title: "Whisper model",
                options: [
                    ("tiny", "Tiny, fastest"),
                    ("base", "Base"),
                    ("small", "Small"),
                    ("medium", "Medium"),
                    ("large-v3-turbo", "Large v3 Turbo (recommended)"),
                    ("large-v3", "Large v3, heaviest"),
                ])
        } else {
            CuratedPicker(
                title: "Parakeet model",
                explicit: config.isExplicit("parakeet_model"),
                options: [
                    ("mlx-community/parakeet-tdt-0.6b-v3", "Parakeet TDT 0.6B v3, multilingual"),
                    ("mlx-community/parakeet-tdt-0.6b-v2", "Parakeet TDT 0.6B v2, English only"),
                ],
                value: config.string(
                    "parakeet_model", default: "mlx-community/parakeet-tdt-0.6b-v3"),
                customTitle: "Repo or path",
                customPrompt: "Hugging Face repo or local path"
            ) { config.set("parakeet_model", to: .string($0)) }
        }
    }

    /// Engines before `huske llm` only know the built-in model and Ollama;
    /// keep their controls, and say what an update brings.
    private var legacyCleanupSection: some View {
        let config = model.config
        let backend = config.string("distill_backend", default: "mlx")
        return Section {
            ConfigToggle(
                key: "distill_enabled",
                title: "Clean up transcripts",
                detail: "With a language model, after each transcript is saved. "
                    + "The original is always kept.")
            Group {
                ConfigPicker(
                    key: "distill_backend", fallback: "mlx",
                    title: "Runs on",
                    detail: backend == "mlx"
                        ? "Downloads on first use and runs on this Mac. Nothing to install." : nil,
                    options: [
                        ("mlx", "Built-in model (Qwen)"),
                        ("ollama", "Ollama"),
                    ])
                if backend == "ollama" {
                    CuratedPicker(
                        title: "Model",
                        explicit: config.isExplicit("distill_model"),
                        options: [
                            ("qwen3.5:0.8b", "Qwen3.5 0.8B, lightest"),
                            ("qwen3.5:2b", "Qwen3.5 2B, a bit stronger"),
                            ("qwen3.5:4b", "Qwen3.5 4B, heavier"),
                        ],
                        value: config.string("distill_model"),
                        customTitle: "Model tag",
                        customPrompt: "Any pulled Ollama tag"
                    ) { config.set("distill_model", to: .string($0)) }
                    CommittingTextField(
                        title: "Endpoint",
                        explicit: config.isExplicit("distill_endpoint"),
                        value: config.string("distill_endpoint", default: "http://127.0.0.1:11434"),
                        prompt: "http://127.0.0.1:11434",
                        monospaced: true
                    ) { config.set("distill_endpoint", to: .string($0)) }
                } else {
                    CuratedPicker(
                        title: "Model",
                        explicit: config.isExplicit("distill_model"),
                        options: [
                            ("mlx-community/Qwen3.5-0.8B-4bit", "Qwen3.5 0.8B, lightest"),
                            ("mlx-community/Qwen3.5-2B-4bit", "Qwen3.5 2B, a bit stronger"),
                            ("mlx-community/Qwen3.5-4B-4bit", "Qwen3.5 4B, heavier"),
                        ],
                        value: config.string(
                            "distill_model", default: "mlx-community/Qwen3.5-0.8B-4bit"),
                        customTitle: "Hugging Face repo",
                        customPrompt: "mlx-community/…"
                    ) { config.set("distill_model", to: .string($0)) }
                }
            }
            .disabled(!config.bool("distill_enabled"))
        } header: {
            Text("Cleanup")
        } footer: {
            FormNote(
                "Update the engine to clean up with Apple Intelligence, a local server, "
                    + "or a cloud provider with your own key.")
        }
    }
}
