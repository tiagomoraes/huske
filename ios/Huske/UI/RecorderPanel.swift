// The recorder while it records. A deck of regular glass with no tint (the
// red belongs to Stop alone) that folds into a mini transport, like Music's
// mini player, so the list stays usable while recording: scroll it, or drag
// the deck down. Tapping the mini transport opens the deck again. Deck and
// mini transport are one piece of glass changing shape (one glass ID in one
// container), never two layers.
//
// Idle, the shutter lives in the library's bottom bar (RootView).
//
// Words and glyphs on the glass use the hierarchical styles (.primary,
// .secondary, .tertiary), never a fixed ink: the glass picks their vibrancy
// for whatever is beneath it, tinted or clear.

import SwiftUI

struct RecorderPanel: View {
    let recorder: RecorderController
    @Binding var expanded: Bool
    @State private var renaming = false
    @State private var draftTitle = ""
    /// The home indicator's strip under the panel. The open deck's glass
    /// runs down into it, like a sheet; its controls stay above it.
    @State private var bottomInset: CGFloat = 0
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let glassID = "recorder"
    /// From the screen's edges to the floating glass, as a sheet sits.
    private static let edgeGap: CGFloat = 10

    var body: some View {
        GlassGroup(spacing: 16) {
            if expanded {
                deck
                    .padding(.bottom, max(0, bottomInset - Self.edgeGap))
                    .glassSurface(in: GlassShape.floating(minimum: 28, fallback: Brand.radiusDeck))
                    .glassMorphID(Self.glassID, in: glass)
                    .padding(.bottom, bottomInset > 0 ? Self.edgeGap : 2)
                    .transition(LiquidGlass.isAvailable ? .identity : .opacity)
            } else {
                mini
                    .glassSurface(in: Capsule(), interactive: true)
                    .glassMorphID(Self.glassID, in: glass)
                    .padding(.bottom, 2)
                    .transition(LiquidGlass.isAvailable ? .identity : .opacity)
            }
        }
        .padding(.horizontal, Self.edgeGap)
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.bottom }) { bottomInset = $0 }
        .ignoresSafeArea(.container, edges: expanded ? .bottom : [])
        .alert("Rename recording", isPresented: $renaming) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") { recorder.renameCurrent(to: draftTitle) }
        }
    }

    private func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        withAnimation(reduceMotion ? .linear(duration: 0.16) : Brand.fold) { expanded = value }
    }

    // MARK: deck

    private var deck: some View {
        VStack(spacing: 10) {
            grabber
            Button {
                draftTitle = recorder.title
                renaming = true
            } label: {
                HStack(spacing: 6) {
                    Text(recorder.title)
                        .font(.ui(.headline, .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "pencil")
                        .font(.ui(.footnote, .semibold))
                        .foregroundStyle(.secondary)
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
                .padding(.top, 6)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 14).onEnded { drag in
                if drag.translation.height > 36 || drag.predictedEndTranslation.height > 120 {
                    setExpanded(false)
                }
            })
    }

    /// The handle a sheet has: says the deck folds down, and does it.
    private var grabber: some View {
        Button {
            setExpanded(false)
        } label: {
            Capsule()
                .fill(.tertiary)
                .frame(width: 36, height: 5)
                .frame(width: 72, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Minimize recorder")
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
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.ui(.caption, .medium))
            .motion(Brand.ease, value: recorder.notice)
        } else {
            HStack(spacing: 6) {
                phaseBadge
                Text("·").foregroundStyle(.tertiary)
                Text(recorder.notice ?? recorder.inputName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
                    .foregroundStyle(.primary)
            case .paused(.interruption):
                StatusDot(color: Brand.warn, size: 7, pulsing: false)
                Text("Paused by a call")
                    .foregroundStyle(Brand.warn)
            case .paused:
                StatusDot(color: Brand.ink3, size: 7, pulsing: false)
                Text("Paused")
                    .foregroundStyle(.secondary)
            case .idle:
                EmptyView()
            }
        }
    }

    /// Stop on the centre line, where the shutter was; Pause to its left.
    private var controls: some View {
        HStack(alignment: .center, spacing: 24) {
            pauseResumeButton
                .frame(maxWidth: .infinity, alignment: .trailing)
            RecordButton(isRecording: true) { recorder.stop() }
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 1)
                .accessibilityHidden(true)
        }
    }

    /// The same quiet button paused or not: only the glyph changes.
    private var pauseResumeButton: some View {
        let paused = recorder.phase != .recording
        return Button {
            recorder.togglePause()
        } label: {
            Image(systemName: paused ? "play.fill" : "pause.fill")
                .font(.ui(.title3, .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.extraLarge)
        .tint(Color.primary)
        .accessibilityLabel(paused ? "Resume recording" : "Pause recording")
    }

    // MARK: mini transport

    private var mini: some View {
        let paused = recorder.phase != .recording
        return HStack(spacing: 4) {
            Button {
                setExpanded(true)
            } label: {
                HStack(spacing: 12) {
                    LogoMark(lit: !paused, fractions: liveFractions)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(recorder.title)
                            .font(.ui(.subheadline, .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(paused ? "Paused · \(Format.duration(recorder.elapsed))" : Format.duration(recorder.elapsed))
                            .font(.figures(.footnote))
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText(value: recorder.elapsed))
                            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: Int(recorder.elapsed))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(paused ? "Paused" : "Recording"), \(recorder.title), \(Format.spokenDuration(recorder.elapsed))")
            .accessibilityHint("Shows the recorder")

            Button {
                recorder.togglePause()
            } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .font(.ui(.body, .semibold))
                    .foregroundStyle(.primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(paused ? "Resume recording" : "Pause recording")

            Button {
                recorder.stop()
            } label: {
                let stop = ShutterFace.geometry(diameter: 34, closed: true)
                RoundedRectangle(cornerRadius: stop.corner, style: .continuous)
                    .fill(Brand.signal)
                    .frame(width: stop.side, height: stop.side)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop and save recording")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .gesture(
            DragGesture(minimumDistance: 14).onEnded { drag in
                if drag.translation.height < -24 { setExpanded(true) }
            })
    }

    /// The live mark's three lines: now, a moment ago, a little before that.
    private var liveFractions: [Double] {
        guard recorder.phase == .recording, !reduceMotion else { return [1, 1, 1] }
        let levels = recorder.levels
        func level(_ age: Int) -> Double {
            let index = levels.count - 1 - age
            return index >= 0 ? Double(levels[index]) : 0
        }
        return [level(0), level(4), level(9)]
    }
}

/// The elapsed time — the largest thing on screen, in light tabular SF numerals,
/// tenths in the tertiary style. Scales with Dynamic Type while keeping clean
/// deck proportions even past the hour mark (`1:02:34.5`).
struct ElapsedReadout: View {
    let elapsed: TimeInterval
    let paused: Bool

    @ScaledMetric(relativeTo: .largeTitle) private var mainSize: CGFloat = 58
    @ScaledMetric(relativeTo: .title2) private var tenthsSize: CGFloat = 26
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tenths = Int((elapsed * 10).rounded(.down)) % 10
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Whole seconds roll over; tenths change in place (10 Hz would
            // be a blur). Reduce Motion: every digit changes in place.
            Text(Format.duration(elapsed))
                .font(.fixedFigures(min(mainSize, 70), .light))
                .foregroundStyle(paused ? .secondary : .primary)
                .contentTransition(reduceMotion ? .identity : .numericText(value: elapsed))
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: Int(elapsed))
            Text(".\(tenths)")
                .font(.fixedFigures(min(tenthsSize, 30), .light))
                .foregroundStyle(.tertiary)
                .contentTransition(.identity)
        }
        .kerning(-1.4)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(paused ? "Paused at" : "Elapsed")
        .accessibilityValue(Format.spokenDuration(elapsed))
    }
}

/// Hardware REC / Stop shutter: `ShutterFace` at 76 pt. The disc tucks in
/// under the finger, and closes in place into the rounded Stop square.
struct RecordButton: View {
    let isRecording: Bool
    let action: () -> Void

    var body: some View {
        // The style draws the shutter: only it knows when it is pressed.
        Button(action: action) { Color.clear }
            .buttonStyle(ShutterStyle(closed: isRecording))
            .accessibilityLabel(isRecording ? "Stop and save recording" : "Start recording")
            .accessibilityAddTraits(.isButton)
    }
}

private struct ShutterStyle: ButtonStyle {
    let closed: Bool

    func makeBody(configuration: Configuration) -> some View {
        Shutter(closed: closed, pressed: configuration.isPressed)
    }
}

private struct Shutter: View {
    let closed: Bool
    let pressed: Bool

    static let size: CGFloat = 76

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ShutterFace(
            diameter: Self.size, closed: closed, pressed: pressed,
            ringColor: Color.primary.opacity(colorScheme == .dark ? 0.24 : 0.16))
            .motion(Brand.easeFast, value: pressed)
            .motion(Brand.ease, value: closed)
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
            context.stroke(base, with: .style(.quaternary), lineWidth: 1)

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
                with: active ? .style(.primary) : .style(.tertiary),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))

            let tip = points.last ?? CGPoint(x: right, y: mid)
            let dotRect = CGRect(x: tip.x - 3.8, y: tip.y - 3.8, width: 7.6, height: 7.6)
            context.fill(Path(ellipseIn: dotRect), with: active ? .color(Brand.signal) : .style(.tertiary))
        }
    }
}
