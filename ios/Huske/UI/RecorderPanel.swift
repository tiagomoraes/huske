// The floating hardware recorder: a jewel-like Liquid Glass shutter when idle,
// morphing into a floating Liquid Glass recording deck while active — editable
// title, large light tabular elapsed clock, the signature "Still water" flowing
// single trace driven by measured audio levels, and centered hardware transport.

import SwiftUI

struct RecorderPanel: View {
    let recorder: RecorderController
    let sync: SyncManager
    @State private var renaming = false
    @State private var draftTitle = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if recorder.phase.isActive {
                activeDeck
                    .padding(.horizontal, 12)
                    .padding(.top, 18)
                    .padding(.bottom, 6)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.96, anchor: .bottom)))
            } else {
                idleDock
                    .padding(.top, 24)
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            // Feather smoothly to 100% opaque canvas well above the caption and
            // top edge of the deck so scrolled library rows never bleed behind text.
            LinearGradient(
                stops: recorder.phase.isActive
                    ? [
                        .init(color: Brand.canvas.opacity(0), location: 0),
                        .init(color: Brand.canvas.opacity(0.92), location: 0.14),
                        .init(color: Brand.canvas, location: 0.34),
                    ]
                    : [
                        .init(color: Brand.canvas.opacity(0), location: 0),
                        .init(color: Brand.canvas.opacity(0.88), location: 0.36),
                        .init(color: Brand.canvas, location: 0.56),
                    ],
                startPoint: .top,
                endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
        .motion(Brand.morph, value: recorder.phase.isActive)
        .sensoryFeedback(trigger: recorder.phase) { old, new in
            switch (old, new) {
            case (.idle, .recording): return .start
            case (_, .idle): return .stop
            case (.recording, .paused), (.paused, .recording): return .impact(weight: .light)
            default: return nil
            }
        }
        .alert("Rename recording", isPresented: $renaming) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") { recorder.renameCurrent(to: draftTitle) }
        }
    }

    // MARK: idle

    private var idleDock: some View {
        VStack(spacing: 10) {
            RecordButton(isRecording: false, glassHalo: true) {
                Task { await recorder.start() }
            }
            .disabled(recorder.isStarting)
            .opacity(recorder.isStarting ? 0.6 : 1)

            Text(idleCaption)
                .font(.ui(.caption))
                .foregroundStyle(Brand.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.bottom, 2)
        }
        .padding(.horizontal, 20)
    }

    private var idleCaption: String {
        if recorder.isStarting { return "Starting…" }
        return sync.isPaired ? "Syncs to \(sync.macName)" : "Recordings stay on this iPhone"
    }

    // MARK: active floating Liquid Glass deck

    private var activeDeck: some View {
        VStack(spacing: 12) {
            Button {
                draftTitle = recorder.title
                renaming = true
            } label: {
                HStack(spacing: 6) {
                    Text(recorder.title)
                        .font(.ui(.headline, .semibold))
                        .foregroundStyle(Brand.ink)
                        .lineLimit(1)
                    Image(systemName: "pencil")
                        .font(.ui(.footnote, .semibold))
                        .foregroundStyle(Brand.ink2)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Title: \(recorder.title). Rename")

            ElapsedReadout(elapsed: recorder.elapsed, paused: recorder.phase != .recording)

            LiveTraceView(
                levels: recorder.levels,
                sampleSeq: recorder.sampleSeq,
                active: recorder.phase == .recording
            )
            .frame(height: 52)
            .accessibilityElement()
            .accessibilityLabel("Input level")
            .accessibilityValue(levelDescription)

            statusLine

            controls
                .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .glassSurface(
            in: RoundedRectangle(cornerRadius: Brand.radiusDeck, style: .continuous),
            tint: Brand.well.opacity(colorScheme == .dark ? 0.62 : 0.76))
    }

    private var levelDescription: String {
        recorder.phase == .recording ? "\(Int(recorder.power.rounded())) decibels" : "Paused"
    }

    @ViewBuilder
    private var statusLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 4) {
                phaseBadge
                Text(recorder.notice ?? recorder.inputName)
                    .foregroundStyle(Brand.ink2)
                    .lineLimit(1)
            }
            .font(.ui(.caption, .medium))
            .motion(Brand.ease, value: recorder.notice)
        } else {
            HStack(spacing: 6) {
                phaseBadge
                Text("·").foregroundStyle(Brand.ink3)
                Text(recorder.notice ?? recorder.inputName)
                    .foregroundStyle(Brand.ink2)
                    .lineLimit(1)
                if recorder.phase == .recording {
                    Text("·").foregroundStyle(Brand.ink3)
                    Text(dbText)
                        .foregroundStyle(Brand.ink2)
                        .monospacedDigit()
                }
            }
            .font(.ui(.caption, .medium))
            .motion(Brand.ease, value: recorder.notice)
        }
    }

    @ViewBuilder
    private var phaseBadge: some View {
        HStack(spacing: 6) {
            switch recorder.phase {
            case .recording:
                StatusDot(color: Brand.signal, size: 7, pulsing: true)
                Text("Recording")
                    .foregroundStyle(Brand.ink)
            case .paused(.interruption):
                StatusDot(color: Brand.warn, size: 7, pulsing: false)
                Text("Paused by a call")
                    .foregroundStyle(Brand.warn)
            case .paused:
                StatusDot(color: Brand.ink3, size: 7, pulsing: false)
                Text("Paused")
                    .foregroundStyle(Brand.ink2)
            case .idle:
                EmptyView()
            }
        }
    }

    private var dbText: String {
        recorder.power <= -159 ? "−∞ dB" : "\(Int(recorder.power.rounded())) dB"
            .replacingOccurrences(of: "-", with: "−")
    }

    /// Stop stays pinned on the exact center vertical axis (same X position as
    /// the idle REC shutter) while Pause sits cleanly to its left.
    private var controls: some View {
        HStack(alignment: .center, spacing: 28) {
            pauseResumeButton
            RecordButton(isRecording: true, glassHalo: false) { recorder.stop() }
            Color.clear
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var pauseResumeButton: some View {
        let paused = recorder.phase != .recording
        Button {
            recorder.togglePause()
        } label: {
            Image(systemName: paused ? "play.fill" : "pause.fill")
                .offset(x: paused ? 1.5 : 0)
        }
        .buttonStyle(
            CircleIconButtonStyle(
                diameter: 52,
                fill: paused ? Brand.ink : Color.primary.opacity(0.08),
                foreground: paused ? Brand.canvas : Brand.ink,
                bordered: !paused,
                elevated: paused))
        .accessibilityLabel(paused ? "Resume recording" : "Pause recording")
    }
}

/// The elapsed time — the largest thing on screen, in light tabular SF numerals,
/// tenths in quiet tertiary ink. Scales with Dynamic Type while keeping clean
/// deck proportions even past the hour mark (`1:02:34.5`).
struct ElapsedReadout: View {
    let elapsed: TimeInterval
    let paused: Bool

    @ScaledMetric(relativeTo: .largeTitle) private var mainSize: CGFloat = 58
    @ScaledMetric(relativeTo: .title2) private var tenthsSize: CGFloat = 26

    var body: some View {
        let tenths = Int((elapsed * 10).rounded(.down)) % 10
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(Format.duration(elapsed))
                .font(.fixedFigures(min(mainSize, 70), .light))
                .foregroundStyle(paused ? Brand.ink2 : Brand.ink)
            Text(".\(tenths)")
                .font(.fixedFigures(min(tenthsSize, 30), .light))
                .foregroundStyle(Brand.ink3)
        }
        .kerning(-1.4)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .contentTransition(.identity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(paused ? "Paused at" : "Elapsed")
        .accessibilityValue(Format.spokenDuration(elapsed))
    }
}

/// Hardware REC / Stop shutter: consistent 76 pt outer diameter across idle &
/// active states so the red disc stays anchored in place as it morphs into a
/// rounded square.
struct RecordButton: View {
    let isRecording: Bool
    var glassHalo: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            let core = RoundedRectangle(cornerRadius: isRecording ? 7 : 31, style: .continuous)
                .fill(Brand.signal)
                .overlay(
                    RoundedRectangle(cornerRadius: isRecording ? 7 : 31, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.22), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom))
                )
                .shadow(
                    color: Brand.signal.opacity(colorScheme == .dark ? 0.30 : 0.26),
                    radius: isRecording ? 4 : 7,
                    y: isRecording ? 1 : 3)
                .frame(width: isRecording ? 26 : 60, height: isRecording ? 26 : 60)

            Group {
                if glassHalo {
                    core
                        .frame(width: 76, height: 76)
                        .glassSurface(in: Circle(), interactive: true)
                } else {
                    ZStack {
                        Circle()
                            .strokeBorder(Brand.ink.opacity(colorScheme == .dark ? 0.28 : 0.22), lineWidth: 2)
                            .frame(width: 76, height: 76)
                        core
                    }
                    .frame(width: 76, height: 76)
                }
            }
            .contentShape(Circle())
            .motion(Brand.ease, value: isRecording)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(isRecording ? "Stop and save recording" : "Start recording")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PressScaleStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.93 : 1)
            .motion(Brand.easeFast, value: configuration.isPressed)
    }
}

/// The signature "Still water" live trace (mirrors macOS `RecordView.LiveTrace`):
/// a single continuous line whose newest sound lives at the red tip on the right
/// and flows leftward, settling calmly into a flat line toward the past.
struct LiveTraceView: View {
    let levels: [Float]
    let sampleSeq: Int
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let right = size.width - 5
            let reach = (size.height / 2) - 4

            // Quiet horizon baseline.
            var base = Path()
            base.move(to: CGPoint(x: 0, y: mid))
            base.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(base, with: .color(Brand.hairline), lineWidth: 1)

            let flat = !active || reduceMotion || levels.isEmpty
            let samples = levels
            let count = max(samples.count, 2)
            let step = right / CGFloat(count - 1)

            var points: [CGPoint] = []
            points.reserveCapacity(count)

            for index in 0..<count {
                let x = CGFloat(index) * step
                var y = mid
                if !flat, index < samples.count {
                    let level = Double(samples[index])
                    let progress = Double(x / max(right, 1))
                    // Advance phase with `sampleSeq` so ripples physically travel
                    // leftward from the tip and settle smoothly into still water.
                    let age = count - 1 - index
                    let k = Double(sampleSeq - age)
                    let falloff = pow(progress, 1.7)
                    let carrier = sin(k * 0.62) * 0.60 + sin(k * 0.21) * 0.40
                    y = mid - reach * CGFloat(level * falloff * carrier)
                }
                points.append(CGPoint(x: x, y: y))
            }

            var path = Path()
            if let first = points.first {
                path.move(to: first)
                for i in 1..<points.count {
                    let previous = points[i - 1]
                    let current = points[i]
                    path.addQuadCurve(
                        to: CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2),
                        control: previous)
                }
                if let last = points.last {
                    path.addLine(to: last)
                }
            }
            context.stroke(
                path,
                with: .color(active ? Brand.ink : Brand.ink3),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))

            let tip = points.last ?? CGPoint(x: right, y: mid)
            let dotRect = CGRect(x: tip.x - 3.8, y: tip.y - 3.8, width: 7.6, height: 7.6)
            context.fill(Path(ellipseIn: dotRect), with: .color(active ? Brand.signal : Brand.ink3))
        }
    }
}
