import HuskeKit
import SwiftUI

/// Walks someone through allowing Huske under Accessibility, which speaker
/// names from call windows need (ADR 0015). The steps follow along: asking
/// ticks the first, the switch flipping in System Settings ticks the second.
struct AccessibilityGuideSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let access = model.accessibility
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Name who's talking in calls")
                    .font(.ui(20, .semibold))
                    .kerning(-0.2)
                    .foregroundStyle(Theme.ink)
                Text(
                    "In Google Meet, Microsoft Teams and Discord calls, Huske can mark what the other "
                        + "side says with the name the call app shows. macOS needs your permission "
                        + "for Huske to read that window."
                )
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 26)
            .padding(.top, 26)
            .padding(.bottom, 20)

            VStack(alignment: .leading, spacing: 14) {
                step(
                    ring: access.trusted || access.asked ? .done : .waiting,
                    title: "Open Accessibility in System Settings",
                    note: "Privacy & Security → Accessibility. The button below takes you there.")
                step(
                    ring: access.trusted ? .done : (access.waiting ? .progress(nil) : .waiting),
                    title: "Turn on Huske",
                    note: "Not in the list? Click +, then choose Huske in Applications.")
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)

            status(access)
                .padding(.horizontal, 26)
                .padding(.bottom, 18)

            Text(
                "Huske only reads the call window while a call app uses your microphone. It never "
                    + "clicks or types there, and the names stay on this Mac."
            )
            .font(.ui(11.5))
            .foregroundStyle(Theme.ink3)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 26)
            .padding(.bottom, 20)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            footer(access)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: 460)
        .background(Theme.canvas)
        .animation(Theme.ease, value: access.trusted)
        .animation(Theme.ease, value: access.waiting)
    }

    private func step(ring: StateRing.Kind, title: String, note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            StateRing(kind: ring, size: 13)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.ui(13.5, .medium))
                    .foregroundStyle(ring == .done ? Theme.ink2 : Theme.ink)
                FieldNote(note)
            }
        }
    }

    @ViewBuilder
    private func status(_ access: AccessibilityAccess) -> some View {
        if access.trusted {
            Text("Allowed. The next lines of a call get names.")
                .font(.ui(13, .semibold))
                .foregroundStyle(Theme.ok)
        } else if access.waiting {
            Text("Waiting for the switch. This updates by itself.")
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink2)
        } else if access.asked {
            Text("Not allowed yet. Open System Settings again to find the switch.")
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink2)
        }
    }

    @ViewBuilder
    private func footer(_ access: AccessibilityAccess) -> some View {
        HStack(spacing: 10) {
            if access.trusted {
                Spacer()
                Button("Done") { access.guideVisible = false }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Turn this off") {
                    model.config.set("call_names", to: .bool(false))
                    access.guideVisible = false
                }
                .buttonStyle(LinkButtonStyle(fontSize: 12.5, tint: Theme.ink2, hoverTint: Theme.ink))
                .help("Stop naming who's talking. Settings → Recording → Calls turns it back on.")
                Spacer()
                Button("Not now") { access.guideVisible = false }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Open System Settings") { access.ask() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
