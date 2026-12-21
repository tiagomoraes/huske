// Settings building blocks: every Settings tab is the system's grouped Form,
// on the system's own ground, and every row in it is built from the pieces
// below.
//
// - A row is a title in plain words, an optional secondary line, and one
//   trailing control (switch, pop-up menu, field or button).
// - A small accent dot after a title marks a key set in the settings file.
// - Writes go through `huske config set` (ConfigStore), so the engine
//   validates every value. Text commits on Return or when focus leaves,
//   never per keystroke, since each write shells out to the engine.

import AppKit
import HuskeKit
import SwiftUI

// MARK: - the page

/// A Settings tab: the system's grouped Form, untouched. Its ground, its
/// controls' shapes and sizes are the system's, so the window follows the
/// person's transparency and contrast settings like any other.
struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Form { content }
            .formStyle(.grouped)
    }
}

/// A section header with an optional plain line under it and a quiet count.
struct SettingsSectionHeader: View {
    let title: String
    var detail: String?
    var explicit = false
    var count: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                SettingTitle(title, explicit: explicit)
                if let detail {
                    Text(detail)
                        .font(.ui(11.5))
                        .fontWeight(.regular)
                        .foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .dimsWhenDisabled()
                }
            }
            Spacer(minLength: 8)
            if let count {
                Text(count)
                    .font(.figures(11.5))
                    .fontWeight(.regular)
                    .foregroundStyle(Theme.ink2)
                    .dimsWhenDisabled()
            }
        }
    }
}

// MARK: - a setting that depends on a switch

/// Words in a setting dim with it. SwiftUI greys a disabled control but not
/// the text beside it: in a grouped Form a disabled row's title and line stay
/// at full strength, so a switched-off group would still read as live. The
/// settings pieces below apply this to their own words, so one
/// `.disabled(!parentOn)` over a group of rows dims all of it alike.
struct DimsWhenDisabled: ViewModifier {
    /// How far a switched-off setting's words fade.
    static let opacity = 0.45

    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .opacity(isEnabled ? 1 : Self.opacity)
            .motion(Theme.easeFast, value: isEnabled)
    }
}

extension View {
    /// Fades these words while the setting they belong to is disabled.
    func dimsWhenDisabled() -> some View {
        modifier(DimsWhenDisabled())
    }
}

// MARK: - titles

/// A setting's title in plain words.
struct SettingTitle: View {
    let title: String
    var explicit = false

    init(_ title: String, explicit: Bool = false) {
        self.title = title
        self.explicit = explicit
    }

    var body: some View {
        Text(title)
            .dimsWhenDisabled()
    }
}

/// The secondary line under a title. Authored copy may carry a Markdown
/// code span for a command.
struct SettingDetail: View {
    let text: String
    var color: Color?

    init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Group {
            if let color {
                Text(.init(text)).foregroundStyle(color)
            } else {
                Text(.init(text))
            }
        }
        .dimsWhenDisabled()
    }
}

// MARK: - rows over config keys

/// A switch over a boolean config key.
struct ConfigToggle: View {
    @Environment(AppModel.self) private var model
    let key: String
    var fallback = false
    let title: String
    var detail: String?

    var body: some View {
        let config = model.config
        Toggle(isOn: config.boolBinding(key, default: fallback)) {
            SettingTitle(title, explicit: config.isExplicit(key))
            if let detail {
                SettingDetail(detail)
            }
        }
    }
}

/// A pop-up menu over a string config key. A saved value outside the list
/// still shows, by its own name, rather than as a blank menu.
struct ConfigPicker: View {
    @Environment(AppModel.self) private var model
    let key: String
    var fallback = ""
    let title: String
    var detail: String?
    let options: [(String, String)] // (value, title)

    var body: some View {
        let config = model.config
        let value = config.string(key, default: fallback)
        Picker(selection: config.stringBinding(key, default: fallback)) {
            ForEach(options, id: \.0) { option in
                Text(option.1).tag(option.0)
            }
            if !options.contains(where: { $0.0 == value }) {
                Text(value).tag(value)
            }
        } label: {
            SettingTitle(title, explicit: config.isExplicit(key))
            if let detail {
                SettingDetail(detail)
            }
        }
        .pickerStyle(.menu)
    }
}

/// A pop-up menu of durations over a numeric config key. A saved value
/// between the presets is kept and listed in order.
struct ConfigDurationPicker: View {
    enum Unit { case seconds, minutes }

    @Environment(AppModel.self) private var model
    let key: String
    let fallback: Double
    let title: String
    var detail: String?
    let unit: Unit
    let presets: [Double]

    var body: some View {
        let config = model.config
        let value = config.double(key, default: fallback)
        let choices = presets.contains(value) ? presets : (presets + [value]).sorted()
        Picker(
            selection: Binding(
                get: { value },
                set: { config.set(key, to: .number($0)) })
        ) {
            ForEach(choices, id: \.self) { choice in
                Text(Self.words(choice, unit)).tag(choice)
            }
        } label: {
            SettingTitle(title, explicit: config.isExplicit(key))
            if let detail {
                SettingDetail(detail)
            }
        }
        .pickerStyle(.menu)
    }

    /// "30 seconds", "1 minute", "15 minutes".
    static func words(_ value: Double, _ unit: Unit) -> String {
        let whole = Int(value.rounded())
        switch unit {
        case .minutes:
            return whole == 1 ? "1 minute" : "\(whole) minutes"
        case .seconds:
            if whole >= 60, whole % 60 == 0 {
                let minutes = whole / 60
                return minutes == 1 ? "1 minute" : "\(minutes) minutes"
            }
            return whole == 1 ? "1 second" : "\(whole) seconds"
        }
    }
}

/// A pop-up over curated, human-titled values, with "Other…" for anything
/// else: choosing it adds a field row under the menu.
struct CuratedPicker: View {
    let title: String
    let explicit: Bool
    let options: [(String, String)] // (value, title)
    let value: String
    /// The field row's title, and what it suggests while empty.
    var customTitle = "Other"
    var customPrompt = ""
    var monospacedCustom = true
    /// The secondary line under the title.
    var detail: String?
    var detailColor: Color?
    /// A small control beside the menu (e.g. ask again for the list).
    var accessory: AnyView?
    let onChange: (String) -> Void

    @State private var customMode = false

    private static let customTag = "__custom__"

    private var isKnown: Bool { options.contains { $0.0 == value } }
    private var showCustomField: Bool { customMode || !isKnown }

    var body: some View {
        if let accessory {
            LabeledContent {
                HStack(spacing: 6) {
                    picker.labelsHidden().fixedSize()
                    accessory
                }
            } label: {
                label
            }
        } else {
            picker
        }
        if showCustomField {
            CommittingTextField(
                title: customTitle,
                value: isKnown ? "" : value,
                prompt: customPrompt,
                monospaced: monospacedCustom
            ) {
                customMode = false
                onChange($0)
            }
        }
    }

    @ViewBuilder
    private var label: some View {
        SettingTitle(title, explicit: explicit)
        if let detail {
            SettingDetail(detail, color: detailColor)
        }
    }

    private var picker: some View {
        Picker(
            selection: Binding(
                get: { showCustomField ? Self.customTag : value },
                set: { selected in
                    if selected == Self.customTag {
                        customMode = true
                    } else {
                        customMode = false
                        onChange(selected)
                    }
                }
            )
        ) {
            ForEach(options, id: \.0) { option in
                Text(option.1).tag(option.0)
            }
            Divider()
            Text("Other…").tag(Self.customTag)
        } label: {
            label
        }
        .pickerStyle(.menu)
    }
}

// MARK: - text

/// A text field row that writes only on Return or when focus leaves.
struct CommittingTextField: View {
    let title: String
    var explicit = false
    var detail: String?
    let value: String
    var prompt: String = ""
    /// Mono for ids, paths and URLs; the system face for words people read.
    var monospaced = false
    var width: CGFloat = 260
    let onCommit: (String) -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.screenRendering) private var rendering

    var body: some View {
        LabeledContent {
            field
                .frame(width: width)
        } label: {
            SettingTitle(title, explicit: explicit)
            if let detail {
                SettingDetail(detail)
            }
        }
    }

    @ViewBuilder
    private var field: some View {
        if rendering {
            Text(value.isEmpty ? prompt : value)
                .font(monospaced ? .code(12) : .ui(13))
                .foregroundStyle(value.isEmpty ? Theme.ink3 : Theme.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .dimsWhenDisabled()
        } else {
            TextField("", text: $draft, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .font(monospaced ? .code(12) : nil)
                .focused($focused)
                .onAppear { draft = value }
                .onChange(of: value) { _, newValue in
                    if !focused { draft = newValue }
                }
                .onSubmit { commit() }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commit() }
                }
        }
    }

    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        guard trimmed != value else { return }
        onCommit(trimmed)
    }
}

/// Multi-line text that writes only when focus leaves or on ⌘↩, in the
/// system's field look. Grows a line at a time, then scrolls.
struct CommittingTextEditor: View {
    let value: String
    var placeholder: String = ""
    var minHeight: CGFloat = 60
    var maxHeight: CGFloat = 200
    let onCommit: (String) -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.screenRendering) private var rendering
    @Environment(\.isEnabled) private var isEnabled

    /// SwiftUI's `TextEditor` stays editable under `.disabled` (its text view
    /// ignores it), so a disabled editor shows its words instead.
    private var showsText: Bool { rendering || !isEnabled }

    /// One line of 13 pt system text with the editor's line spacing.
    private static let lineHeight: CGFloat = 19
    private static let verticalInset: CGFloat = 12

    private var height: CGFloat {
        let text = showsText ? value : draft
        let lines = max(
            text.components(separatedBy: "\n").count,
            text.isEmpty ? placeholder.components(separatedBy: "\n").count : 1)
        let natural = CGFloat(lines) * Self.lineHeight + Self.verticalInset + 4
        return min(max(natural, minHeight), maxHeight)
    }

    private var overflows: Bool {
        CGFloat(draft.components(separatedBy: "\n").count) * Self.lineHeight + Self.verticalInset + 4
            > maxHeight
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if showsText {
                Text(value.isEmpty ? placeholder : value)
                    .font(.ui(13))
                    .foregroundStyle(value.isEmpty ? Theme.ink3 : Theme.ink)
                    .lineSpacing(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .dimsWhenDisabled()
                    // Still a text field to VoiceOver, announced as dimmed.
                    .accessibilityRepresentation {
                        TextField(placeholder, text: .constant(value))
                    }
            } else {
                TextEditor(text: $draft)
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(overflows ? .automatic : .never)
                    .focused($focused)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 6)
                    .accessibilityLabel(placeholder)
                if draft.isEmpty {
                    Text(placeholder)
                        .font(.ui(13))
                        .foregroundStyle(Theme.ink3)
                        .lineSpacing(2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height, alignment: .topLeading)
        .motion(Theme.easeFast, value: height)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                .fill(Theme.selection.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous)
                .strokeBorder(Theme.accent.opacity(focused ? 0.55 : 0), lineWidth: 1)
        )
        .motion(Theme.easeFast, value: focused)
        // ⌘↩ commits without leaving the field. Mounted only while focused,
        // so two editors on one page never fight over the shortcut.
        .background {
            if focused {
                Button("") { commit() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .onAppear { draft = value }
        .onChange(of: value) { _, newValue in
            if !focused { draft = newValue }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commit() }
        }
    }

    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != value.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        onCommit(trimmed)
    }
}

// MARK: - folders and files

/// A folder setting: its path under the title, Choose… and Show in Finder.
struct PathRow: View {
    let title: String
    var explicit = false
    let path: String
    let onPick: (String) -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                Button("Choose…") { choose() }
                IconButton(symbol: "folder", help: "Show in Finder") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
                .disabled(path.isEmpty)
            }
        } label: {
            SettingTitle(title, explicit: explicit)
            Text(path.isEmpty ? "Not set" : EngineSwitchRow.tildeAbbreviated(path))
                .font(.code(11))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(path)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url.path)
        }
    }
}

/// Where the settings live, and the way to read them again after editing
/// the file by hand.
struct SettingsFileRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let path = model.config.snapshot?.path ?? "~/.config/huske/config.toml"
        LabeledContent {
            Button("Reload") {
                Task { await model.config.reload(binary: model.binaryURL) }
            }
            .disabled(model.config.loading)
            .help("Read the settings file again, after editing it by hand")
        } label: {
            Text("Settings file")
            Text(EngineSwitchRow.tildeAbbreviated(path))
                .font(.code(11))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}

// MARK: - notices

/// A sentence that needs attention, as a row: a small state symbol, the
/// words, and the way out beside them.
struct SettingsNoticeRow: View {
    let kind: Notice.Kind
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
                .accessibilityHidden(true)
                .dimsWhenDisabled()
            Text(.init(text))
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dimsWhenDisabled()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch kind {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch kind {
        case .info: return Theme.info
        case .warning: return Theme.warn
        case .error: return Theme.err
        }
    }
}

/// A row that says something is on its way.
struct SettingsProgressRow: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(Theme.ink2)
        }
    }
}

/// A footnote under a section. Authored copy may carry a Markdown code span
/// for a command or a variable.
struct SettingsFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(.init(text))
            .font(.ui(11.5))
            .foregroundStyle(Theme.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - kept for screens outside Settings

/// One plain explanatory line under a control.
struct FieldNote: View {
    let text: String
    var color: Color = Theme.ink2

    init(_ text: String, color: Color = Theme.ink2) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(.init(text))
            .font(.ui(11.5))
            .foregroundStyle(color)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .dimsWhenDisabled()
    }
}

/// The trailing switch drawn statically under the offscreen renderer, which
/// cannot draw AppKit switches.
struct SwitchStandIn: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? Theme.accent : Theme.field)
            .overlay(Capsule().strokeBorder(Theme.hairline.opacity(isOn ? 0 : 0.8), lineWidth: 1))
            .frame(width: 28, height: 16)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.18), radius: 0.8, y: 0.5)
                    .frame(width: 13, height: 13)
                    .padding(1.5)
            }
    }
}
