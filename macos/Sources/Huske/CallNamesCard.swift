import AppKit
import HuskeKit
import SwiftUI

/// Speaker names from call windows (ADR 0015): the switch, the Accessibility
/// permission it needs, and the person's own names. The engine does the work
/// through `huske-callwatch`; macOS asks the app that started the engine, so
/// the permission is Huske's (`AccessibilityAccess`), and the guide sheet
/// walks someone through allowing it.
struct CallNamesSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering

    var body: some View {
        let config = model.config
        Section {
            ConfigToggle(
                key: "call_names", fallback: true,
                title: "Names from calls",
                detail: "Meet, Teams and Discord tell Huske who is talking. A line stays "
                    + "unnamed when that isn't clear.")
            // Off, the permission and your names stay in view, dimmed.
            Group {
                LabeledContent {
                    if model.accessibility.trusted {
                        Text("Allowed")
                            .dimsWhenDisabled()
                    } else {
                        Button("Allow…") { model.accessibility.showGuide() }
                    }
                } label: {
                    SettingTitle("Accessibility")
                    SettingDetail(
                        "Huske reads names from the call window. It never clicks or changes anything there.")
                }
                CommittingTextField(
                    title: "Your names",
                    explicit: config.isExplicit("my_names"),
                    detail: "How call apps show you, separated by commas. The other side never "
                        + "sees this, and your Mac's name always counts.",
                    value: config.stringList("my_names").joined(separator: ", "),
                    prompt: rendering || model.isDemo ? "Alex Morgan, alexm" : NSFullUserName(),
                    width: 220
                ) { commitNames($0) }
            }
            .disabled(!config.bool("call_names", default: true))
        } header: {
            Text("Calls")
        }
    }

    private func commitNames(_ text: String) {
        let names = text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard names != model.config.stringList("my_names") else { return }
        if names.isEmpty {
            model.config.unset("my_names")
        } else {
            model.config.set("my_names", to: .array(names.map { .string($0) }))
        }
    }
}
