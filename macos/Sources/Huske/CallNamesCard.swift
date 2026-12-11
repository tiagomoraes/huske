import AppKit
import ApplicationServices
import HuskeKit
import SwiftUI

/// Speaker names from call windows (ADR 0015): the switch, the Accessibility
/// permission it needs, and the person's own names. The engine does the work
/// through `huske-callwatch`; macOS asks the app that started the engine, so
/// the permission is Huske's, and this card can check it directly.
struct CallNamesCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    @State private var trusted = AXIsProcessTrusted()

    /// The Accessibility list in System Settings.
    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")

    var body: some View {
        let config = model.config
        Card {
            VStack(alignment: .leading, spacing: 13) {
                SectionLabel("Calls")
                SettingToggle(
                    isOn: config.boolBinding("call_names", default: true),
                    title: "Name who's talking",
                    subtitle: "In Google Meet, Microsoft Teams and Discord calls, the other side's lines get the name the call app shows for whoever is talking. A line stays unnamed when that isn't clear.")
                if config.bool("call_names", default: true) {
                    LabeledRow("Accessibility", explicit: false) {
                        permission
                    }
                    LabeledRow("Your names", explicit: config.isExplicit("my_names")) {
                        VStack(alignment: .leading, spacing: 6) {
                            CommittingTextField(
                                value: config.stringList("my_names").joined(separator: ", "),
                                prompt: rendering ? "Alex Morgan, alexm" : NSFullUserName(),
                                font: .brandSans(12.5)
                            ) { commitNames($0) }
                            FieldNote(
                                "How call apps show you, separated by commas. Never given to the other side; your Mac's name always counts.")
                        }
                        .frame(maxWidth: ConfigView.proseWidth, alignment: .leading)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
    }

    @ViewBuilder
    private var permission: some View {
        if trusted {
            FieldNote("Allowed.")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button("Allow in System Settings…") { askForPermission() }
                    .buttonStyle(SecondaryButtonStyle())
                FieldNote(
                    "Huske reads names from the call window. Nothing in the call app is clicked or changed.")
            }
            .frame(maxWidth: ConfigView.proseWidth, alignment: .leading)
        }
    }

    private func askForPermission() {
        // Asking puts Huske in the Accessibility list (and shows macOS's own
        // prompt the first time); the pane is where the switch is.
        trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if !trusted, let url = Self.settingsURL {
            NSWorkspace.shared.open(url)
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
