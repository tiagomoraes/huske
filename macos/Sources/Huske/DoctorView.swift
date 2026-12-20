import HuskeKit
import SwiftUI

/// The Engine tab: which engine Huske drives, and a check of everything it
/// needs (audio devices, permissions, models, write paths).
struct DoctorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsForm {
            EngineInUseSection()
            checkSection
            if let report = model.doctorReport, !report.inputDevices.isEmpty {
                devicesSection(report)
            }
        }
    }

    private var summary: String? {
        guard let report = model.doctorReport, !model.doctorRunning else { return nil }
        let failed = report.checks.filter { !$0.ok }.count
        if report.ok { return "All passed" }
        return failed == 1 ? "1 issue" : "\(failed) issues"
    }

    private var checkSection: some View {
        Section {
            LabeledContent {
                if model.doctorRunning {
                    ProgressView().controlSize(.small)
                } else {
                    Button(model.doctorReport == nil ? "Run checks" : "Run again") {
                        model.runDoctor()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } label: {
                Text(model.doctorReport == nil ? "No results yet" : "Results")
                Text(
                    model.doctorRunning
                        ? "Listening to the microphone for a second…"
                        : "Run after installing, changing audio devices or granting permissions.")
            }
            if let error = model.doctorError {
                SettingsNoticeRow(kind: .error, text: error)
            }
            if let report = model.doctorReport {
                ForEach(Array(report.checks.enumerated()), id: \.offset) { _, check in
                    CheckRow(check: check)
                }
            }
        } header: {
            SettingsSectionHeader(
                title: "Check setup",
                detail: "Audio devices, permissions, models and write paths.",
                count: summary)
        }
    }

    private func devicesSection(_ report: DoctorReport) -> some View {
        Section {
            ForEach(report.inputDevices) { device in
                LabeledContent(device.name) {
                    Text(Self.deviceFormat(channels: device.channels, sampleRate: device.sampleRate))
                        .font(.figures(12.5))
                }
            }
        } header: {
            Text("Input devices")
        }
    }
}

extension DoctorView {
    /// "Mono · 48 kHz": the words a person would use, not "1ch · 48000 Hz"
    /// (which also picked up the locale's thousands separator).
    static func deviceFormat(channels: Int, sampleRate: Double) -> String {
        let layout: String
        switch channels {
        case 1: layout = "Mono"
        case 2: layout = "Stereo"
        default: layout = "\(channels) channels"
        }
        let khz = sampleRate / 1000
        let rate = khz == khz.rounded()
            ? "\(Int(khz)) kHz"
            : String(format: "%.1f kHz", locale: Locale(identifier: "en_US_POSIX"), khz)
        return "\(layout) · \(rate)"
    }
}

/// One check as a row: a small state symbol, the check, what the engine
/// found, and the way to fix it when it failed.
struct CheckRow: View {
    let check: DoctorCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: check.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(check.ok ? Theme.ok : Theme.err)
                    .accessibilityLabel(check.ok ? "Passed" : "Failed")
                Text(Self.displayName(check.name))
                    .foregroundStyle(Theme.ink)
                    .layoutPriority(1)
                Spacer(minLength: 16)
                Text(check.detail)
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !check.ok, let hint = check.hint {
                Text(hint)
                    .font(.ui(11.5))
                    .foregroundStyle(Theme.warn)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 22)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Check names arrive as the engine's words ("mic sample"); sentence-case
    /// plain words, but leave package names ("parakeet-mlx") as they are.
    static func displayName(_ name: String) -> String {
        guard !name.contains(where: { $0 == "-" || $0 == "_" || $0 == "." }) else { return name }
        return StatusPill.sentenceCase(name)
    }
}
