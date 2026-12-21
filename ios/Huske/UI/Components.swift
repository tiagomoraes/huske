// Shared iOS components — "Água parada" (still water).
// - Content sits on the canvas; groups are the system's (`Form`, `List`).
// - Buttons are the system's: `.borderedProminent`, `.bordered`, and glass
//   (`Glass.swift`) only for controls that float over content.
// - Red (`Brand.signal`) is the recording light and nothing else.
// - State is a glyph (`StateRing`) and plain words, never a capsule badge.

import SwiftUI

/// The mark at rest (no red light, quiet ink) for empty states, matching macOS
/// `QuietMark`.
struct QuietMark: View {
    var size: CGFloat = 44

    var body: some View {
        LogoMark(lit: false, lineColor: Brand.ink3)
            .frame(width: size, height: size)
    }
}

/// Unified inline notice banner with optical first-text-baseline icon alignment.
struct NoticeBanner: View {
    enum Tone {
        case info, ok, warn, error

        var color: Color {
            switch self {
            case .info: return Brand.info
            case .ok: return Brand.ok
            case .warn: return Brand.warn
            case .error: return Brand.err
            }
        }

        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .ok: return "checkmark.circle.fill"
            case .warn: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }
    }

    let text: String
    let tone: Tone

    var body: some View {
        NoticeRow(text: text, tone: tone)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Brand.radiusMD, style: .continuous)
                    .fill(tone.color.opacity(0.10)))
    }
}

/// The same notice as a plain row, for inside a `Form` section (the
/// section is already the card).
struct NoticeRow: View {
    let text: String
    let tone: NoticeBanner.Tone

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: tone.symbol)
                .font(.ui(.subheadline, .medium))
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            Text(text)
                .font(.ui(.subheadline))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A gently breathing status dot; completely static (zero animation loop) when
/// idle or under Reduce Motion.
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 7
    var pulsing = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if pulsing && !reduceMotion {
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .phaseAnimator([false, true]) { dot, dim in
                    dot.opacity(dim ? 0.34 : 1)
                } animation: { _ in
                    .easeInOut(duration: 1.1)
                }
                .accessibilityHidden(true)
        } else {
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// The state ring (shared visually with macOS `StateRing`): a small circle
/// that fills as a recording moves through the pipeline. Hairline = waiting,
/// ink2 = held by the Mac, crisp ink arc = work happening now, signal dot =
/// live recording, check = done, crimson icon = failed.
struct StateRing: View {
    enum Kind: Equatable {
        case waiting
        case held
        case progress(Double?)
        case live
        case done
        case failed
    }

    let kind: Kind
    var size: CGFloat = 12

    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch kind {
            case .waiting:
                Circle().strokeBorder(Brand.ink3, lineWidth: 1.25)
            case .held:
                Circle().strokeBorder(Brand.ink2, lineWidth: 1.25)
            case .progress(let fraction):
                Circle().strokeBorder(Brand.ink3.opacity(0.55), lineWidth: 1.25)
                Circle()
                    .trim(from: 0, to: fraction.map { max(0.06, min($0, 1)) } ?? 0.28)
                    .stroke(Brand.ink, style: StrokeStyle(lineWidth: 1.9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .rotationEffect(.degrees(fraction == nil && spin ? 360 : 0))
                    .padding(1)
            case .live:
                StatusDot(color: Brand.signal, size: size * 0.65, pulsing: true)
            case .done:
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.78, weight: .semibold))
                    .foregroundStyle(Brand.ink2)
            case .failed:
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: size, weight: .regular))
                    .foregroundStyle(Brand.err)
            }
        }
        .frame(width: size, height: size)
        .onAppear { startSpin() }
        .onChange(of: kind) { startSpin() }
        .onChange(of: reduceMotion) { startSpin() }
        .accessibilityHidden(true)
    }

    private func startSpin() {
        guard case .progress(nil) = kind, !reduceMotion else {
            spin = false
            return
        }
        withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { spin = true }
    }
}

/// Where a recording is, in plain words beside its state ring. No container.
/// A transcribed recording shows nothing (its serif excerpt speaks for it)
/// unless `showsDone` is set.
struct SyncBadgeView: View {
    let badge: SyncBadge
    var compact = true
    var showsDone = false

    var body: some View {
        if badge == .transcribed && !showsDone {
            EmptyView()
        } else {
            HStack(spacing: 6) {
                StateRing(kind: badge.ringKind, size: compact ? 11 : 12)
                Text(badge.label)
                    .font(.figures(compact ? .footnote : .subheadline))
                    .foregroundStyle(badge.isProblem ? Brand.err : Brand.ink2)
                    .lineLimit(1)
                    .accessibilityLabel(badge.accessibilityLabel)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

extension SyncBadge {
    var ringKind: StateRing.Kind {
        switch self {
        case .recording: return .live
        case .onPhone, .waitingForMac: return .waiting
        case .uploading(let fraction): return .progress(fraction)
        case .onMac, .queued, .retryingOnMac, .partial: return .held
        case let .transcribing(done, total, fraction):
            if let fraction, fraction > 0 { return .progress(min(fraction, 1)) }
            if fraction == nil, let done, let total, total > 0, done > 1 {
                return .progress(Double(done - 1) / Double(total))
            }
            return .progress(nil)
        case .transcribed: return .done
        case .failed, .sendFailed, .damaged: return .failed
        }
    }

    var isProblem: Bool {
        switch self {
        case .failed, .sendFailed, .damaged: return true
        default: return false
        }
    }
}

extension SyncBadge.Tone {
    var color: Color {
        switch self {
        case .recording: return Brand.signal
        case .neutral: return Brand.ink2
        case .active: return Brand.ink
        case .info: return Brand.ink2
        case .ok: return Brand.ok
        case .error: return Brand.err
        }
    }
}

// MARK: - formatting

enum Format {
    private static let minuteSecondFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.minute, .second]
        return formatter
    }()

    private static let hourMinuteFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute]
        return formatter
    }()

    /// 75 → "1:15", 3725 → "1:02:05".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Spoken form for VoiceOver: "1 minute, 15 seconds".
    static func spokenDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let formatter = clamped >= 3600 ? hourMinuteFormatter : minuteSecondFormatter
        return formatter.string(from: clamped) ?? ""
    }

    static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// "Today", "Yesterday", "Mon 17 Nov", "17 Nov 2025".
    static func dayHeader(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        if sameYear {
            return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return day.formatted(.dateTime.day().month(.abbreviated).year())
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        // Non-breaking spaces: "25 minutes ago" wraps as one piece, never
        // as "25" at the end of a line and "minutes ago" on the next.
        let text = now.timeIntervalSince(date) < 45
            ? "just now"
            : date.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// Shared deletion warning across Library and Detail screens.
    static func deleteMessage(for recording: Recording, macName: String) -> String {
        if recording.transcript != nil || recording.sync.uploadedAt != nil {
            return "This removes the audio and transcript from this iPhone. The copy on \(macName) is kept."
        }
        return "This recording hasn't reached your Mac yet. Deleting it removes it for good."
    }
}
