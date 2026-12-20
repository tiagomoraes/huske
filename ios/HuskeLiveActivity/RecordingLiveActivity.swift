// Lock Screen banner + Dynamic Island for a recording in progress.
// Mirrors "Água parada" (still water): obsidian ground, crisp ink, tabular
// light numerals, and signal red reserved strictly for recording.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            LockScreenView(state: context.state, recordingID: context.attributes.recordingID)
                .activityBackgroundTint(Brand.Live.bg.opacity(0.88))
                .activitySystemActionForegroundColor(Brand.Live.ink)
                .widgetURL(URL(string: "huske://recording/\(context.attributes.recordingID)"))
        } dynamicIsland: { context in
            let state = context.state
            let id = context.attributes.recordingID
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StateLine(state: state, compact: true)
                        .padding(.leading, 8)
                        .padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ElapsedTime(state: state, baseSize: 24, alignment: .trailing, scales: false)
                        .padding(.trailing, 8)
                        .padding(.top, 2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(state.title)
                                .font(.ui(.subheadline, .semibold))
                                .foregroundStyle(Brand.Live.ink)
                                .lineLimit(1)
                            DetailLine(state: state)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if state.phase != .saved {
                            Controls(state: state, recordingID: id, diameter: 44)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                PhaseGlyph(phase: state.phase, warn: state.pauseReason != nil, size: 10)
                    .padding(.leading, 4)
            } compactTrailing: {
                ElapsedTime(
                    state: state,
                    baseSize: 14,
                    weight: .medium,
                    alignment: .trailing,
                    tint: state.phase == .recording ? Brand.Live.signal : Brand.Live.ink2,
                    scales: false
                )
                .frame(width: state.compactTimerWidth)
                .padding(.trailing, 4)
            } minimal: {
                PhaseGlyph(phase: state.phase, warn: state.pauseReason != nil, size: 10)
            }
            .keylineTint(state.phase == .recording ? Brand.Live.signal : Brand.Live.ink2)
            .widgetURL(URL(string: "huske://recording/\(id)"))
        }
    }
}

// MARK: - Lock Screen

private struct LockScreenView: View {
    let state: RecordingActivityAttributes.ContentState
    let recordingID: String
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                StateLine(state: state, compact: false)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    LogoMark(lit: true, spineColor: Brand.Live.signal, lineColor: Brand.Live.ink2)
                        .frame(width: 13, height: 13)
                    Text("Huske")
                        .font(.ui(.footnote, .semibold))
                        .foregroundStyle(Brand.Live.ink2)
                }
                .accessibilityHidden(true)
            }
            Text(state.title)
                .font(.ui(.headline, .semibold))
                .foregroundStyle(Brand.Live.ink)
                .lineLimit(1)
                .padding(.top, 8)
            HStack(alignment: .center, spacing: 12) {
                ElapsedTime(state: state, baseSize: 40, alignment: .leading, scales: true)
                if state.phase == .saved {
                    Text("Saved on this iPhone")
                        .font(.ui(.footnote))
                        .foregroundStyle(Brand.Live.ink2)
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    Controls(state: state, recordingID: recordingID, diameter: 46)
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .opacity(isLuminanceReduced ? 0.78 : 1)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - pieces

private struct ElapsedTime: View {
    let state: RecordingActivityAttributes.ContentState
    let baseSize: CGFloat
    var weight: Font.Weight = .light
    let alignment: Alignment
    var tint: Color?
    var scales: Bool = true

    @ScaledMetric(relativeTo: .largeTitle) private var scaledLargeSize: CGFloat = 40

    private var fontSize: CGFloat {
        scales ? min(scaledLargeSize * (baseSize / 40.0), baseSize * 1.2) : baseSize
    }

    var body: some View {
        timer
            .font(.fixedFigures(fontSize, weight))
            .foregroundStyle(tint ?? (state.phase == .recording ? Brand.Live.ink : Brand.Live.ink2))
            .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: alignment)
            .accessibilityLabel(state.phase == .recording ? "Elapsed" : "Recorded")
    }

    @ViewBuilder private var timer: some View {
        if state.phase == .saved {
            let seconds = max(0, state.elapsed)
            Text(Duration.seconds(seconds).formatted(
                .time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)))
        } else {
            Text(timerInterval: state.timerRange, pauseTime: state.pausedAt, countsDown: false, showsHours: true)
        }
    }
}

private struct StateLine: View {
    let state: RecordingActivityAttributes.ContentState
    /// True in the narrow Dynamic Island leading region so text never collides
    /// with the TrueDepth camera sensor.
    let compact: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            PhaseGlyph(phase: state.phase, warn: state.pauseReason != nil, size: 8.5)
            Text(words)
                .font(compact ? .fixedUI(13.5, .medium) : .ui(.footnote, .medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var words: String {
        switch state.phase {
        case .recording: return "Recording"
        case .paused:
            if compact || state.pauseReason == nil { return "Paused" }
            return "Paused by a call"
        case .saved: return "Saved"
        }
    }

    private var color: Color {
        switch state.phase {
        case .recording: return Brand.Live.ink
        case .paused: return state.pauseReason == nil ? Brand.Live.ink : Brand.Live.warn
        case .saved: return Brand.Live.ink2
        }
    }
}

private struct DetailLine: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        switch state.phase {
        case .recording:
            EmptyView()
        case .paused:
            Text(state.pauseReason != nil ? "Paused by a call · Tap resume" : "Tap resume to continue")
                .font(.ui(.footnote))
                .foregroundStyle(state.pauseReason != nil ? Brand.Live.warn : Brand.Live.ink2)
                .lineLimit(1)
        case .saved:
            Text("Saved on this iPhone")
                .font(.ui(.footnote))
                .foregroundStyle(Brand.Live.ink2)
                .lineLimit(1)
        }
    }
}

private struct PhaseGlyph: View {
    let phase: RecordingActivityAttributes.ContentState.Phase
    var warn: Bool = false
    let size: CGFloat

    var body: some View {
        Group {
            switch phase {
            case .recording:
                Circle()
                    .fill(Brand.Live.signal)
                    .frame(width: size, height: size)
            case .paused:
                Image(systemName: "pause.fill")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(warn ? Brand.Live.warn : Brand.Live.ink2)
            case .saved:
                Image(systemName: "checkmark")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(Brand.Live.ok)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Controls: View {
    let state: RecordingActivityAttributes.ContentState
    let recordingID: String
    let diameter: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            Button(intent: PauseResumeRecordingIntent(recordingID: recordingID)) {
                PauseResumeFace(paused: state.phase == .paused, diameter: diameter)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.phase == .paused ? "Resume recording" : "Pause recording")

            Button(intent: StopRecordingIntent(recordingID: recordingID)) {
                StopFace(diameter: diameter)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop and save recording")
        }
    }
}

private struct PauseResumeFace: View {
    let paused: Bool
    let diameter: CGFloat

    var body: some View {
        ZStack {
            if paused {
                Circle().fill(Brand.Live.ink)
                Image(systemName: "play.fill")
                    .font(.system(size: diameter * 0.36, weight: .semibold))
                    .foregroundStyle(Brand.Live.bg)
                    .offset(x: diameter * 0.03)
            } else {
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                Image(systemName: "pause.fill")
                    .font(.system(size: diameter * 0.34, weight: .semibold))
                    .foregroundStyle(Brand.Live.ink)
            }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
    }
}

private struct StopFace: View {
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Brand.Live.ink.opacity(0.32), lineWidth: 1.5)
            RoundedRectangle(cornerRadius: diameter * 0.09, style: .continuous)
                .fill(Brand.Live.signal)
                .frame(width: diameter * 0.38, height: diameter * 0.38)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
    }
}

// MARK: - previews

#if DEBUG
private extension RecordingActivityAttributes {
    static let preview = RecordingActivityAttributes(recordingID: "preview", startedAt: .now)
}

private extension RecordingActivityAttributes.ContentState {
    static let recording = Self(
        phase: .recording, title: "Supplier call — follow-up",
        timerStart: .now.addingTimeInterval(-754), pausedAt: nil, pauseReason: nil)
    static let paused = Self(
        phase: .paused, title: "Design review",
        timerStart: .now.addingTimeInterval(-1834), pausedAt: .now, pauseReason: "Phone call")
    static let saved = Self(
        phase: .saved, title: "Design review",
        timerStart: .now.addingTimeInterval(-1834), pausedAt: .now, pauseReason: nil)
}

#Preview("Lock Screen", as: .content, using: RecordingActivityAttributes.preview) {
    RecordingLiveActivity()
} contentStates: {
    RecordingActivityAttributes.ContentState.recording
    RecordingActivityAttributes.ContentState.paused
    RecordingActivityAttributes.ContentState.saved
}

#Preview("Island expanded", as: .dynamicIsland(.expanded), using: RecordingActivityAttributes.preview) {
    RecordingLiveActivity()
} contentStates: {
    RecordingActivityAttributes.ContentState.recording
    RecordingActivityAttributes.ContentState.paused
    RecordingActivityAttributes.ContentState.saved
}

#Preview("Island compact", as: .dynamicIsland(.compact), using: RecordingActivityAttributes.preview) {
    RecordingLiveActivity()
} contentStates: {
    RecordingActivityAttributes.ContentState.recording
}
#endif
