// One recording, laid out like a document: quiet date line, bold title,
// state line, then what was said in New York serif with its time into the
// audio in the margin, and quiet details below. The actions (Copy, Share,
// More) are one glass group in the navigation bar; the player floats at
// the bottom in its own glass bar, at hand while reading. Tapping a time in
// the margin plays from there.

import SwiftUI
import UIKit

struct RecordingDetailView: View {
    let recordingID: String
    let library: LibraryStore
    let sync: SyncManager
    let recorder: RecorderController

    @State private var player = AudioPlayerModel()
    @State private var renaming = false
    @State private var draftTitle = ""
    @State private var confirmingDelete = false
    @State private var showNavTitle = false
    @State private var copiedWithTimestamps = false
    @State private var copiedTranscript = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let recording = library.recording(id: recordingID) {
                content(recording)
            } else {
                ContentUnavailableView("Recording deleted", systemImage: "waveform.slash")
                    .foregroundStyle(Brand.ink2)
            }
        }
        .background(Brand.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { player.stop() }
    }

    private var canPlay: Bool { player.isAvailable && !recorder.phase.isActive }

    @ViewBuilder
    private func content(_ recording: Recording) -> some View {
        let badge = sync.badge(for: recording)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header(recording, badge: badge)
                if recording.capture == .inProgress {
                    HStack(spacing: 10) {
                        StatusDot(color: Brand.signal, size: 8, pulsing: true)
                        Text("Recording in progress")
                            .font(.ui(.subheadline, .medium))
                            .foregroundStyle(Brand.ink)
                    }
                }
                if let note = recording.note {
                    NoticeBanner(text: note, tone: recording.capture == .damaged ? .error : .info)
                }
                if copiedWithTimestamps {
                    NoticeBanner(text: "Transcript copied with timestamps.", tone: .ok)
                        .transition(.opacity)
                }
                TranscriptSection(
                    recording: recording, badge: badge, macName: sync.macName,
                    onPlayFrom: recording.capture == .complete && canPlay
                        ? { seconds in
                            player.seek(to: seconds)
                            if !player.isPlaying { player.play() }
                        } : nil)
                DetailsFooter(recording: recording, macName: sync.macName)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .motion(Brand.easeFast, value: copiedWithTimestamps)
        }
        .softBottomScrollEdge()
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top > 76
        } action: { _, scrolledPastHeader in
            showNavTitle = scrolledPastHeader
        }
        .navigationTitle(showNavTitle ? recording.title : "")
        .bottomBar {
            if recording.capture == .complete {
                PlayerBar(player: player, recordingActive: recorder.phase.isActive)
            }
        }
        .task(id: recording.capture) {
            if recording.capture == .complete {
                await player.load(url: library.audioURL(for: recording), fallbackDuration: recording.duration)
            }
        }
        .task(id: copiedWithTimestamps) {
            guard copiedWithTimestamps else { return }
            try? await Task.sleep(for: .seconds(1.8))
            copiedWithTimestamps = false
        }
        .task(id: copiedTranscript) {
            guard copiedTranscript else { return }
            try? await Task.sleep(for: .seconds(2.5))
            copiedTranscript = false
        }
        .toolbar {
            // One group, icons only: on iOS 26 it shares one glass capsule.
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let text = copyableText(recording) {
                    CopyTranscriptButton(text: text, copied: $copiedTranscript)
                }
                if recording.capture == .complete {
                    ShareLink(
                        item: library.audioURL(for: recording),
                        preview: SharePreview(recording.title, image: Image(systemName: "waveform"))
                    ) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share audio")
                }
                moreMenu(recording)
            }
        }
        .alert("Rename recording", isPresented: $renaming) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if recording.id == recorder.recordingID {
                    recorder.renameCurrent(to: draftTitle)
                } else {
                    library.rename(recording.id, to: draftTitle)
                }
            }
        }
    }

    private func copyableText(_ recording: Recording) -> String? {
        if let markdown = recording.transcript?.markdown, !markdown.isEmpty { return TranscriptText.plain(markdown) }
        if let parts = recording.partialTranscript, !parts.markdown.isEmpty { return TranscriptText.plain(parts.markdown) }
        return nil
    }

    private func moreMenu(_ recording: Recording) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") {
                draftTitle = recording.title
                renaming = true
            }
            if let markdown = recording.transcript?.markdown {
                ShareLink(item: markdown) {
                    Label("Share Transcript", systemImage: "text.quote")
                }
                Button("Copy with Timestamps", systemImage: "clock") {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    copiedWithTimestamps = true
                    DispatchQueue.global(qos: .userInitiated).async {
                        UIPasteboard.general.string = markdown
                    }
                }
            }
            if recording.capture != .inProgress {
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmingDelete = true
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More")
        // The question comes from the button that asked it.
        .confirmationDialog("Delete “\(recording.title)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Recording", role: .destructive) {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                player.stop()
                library.delete(recording.id)
                dismiss()
            }
        } message: {
            Text(Format.deleteMessage(for: recording, macName: sync.macName))
        }
    }

    private func header(_ recording: Recording, badge: SyncBadge) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(recording.startedAt.formatted(.dateTime.weekday(.wide).day().month(.wide))
                 + " · " + Format.clock(recording.startedAt) + " · " + Format.duration(recording.duration))
                .font(.figures(.footnote))
                .foregroundStyle(Brand.ink2)
            Button {
                draftTitle = recording.title
                renaming = true
            } label: {
                Text(recording.title)
                    .font(.ui(.title, .semibold))
                    .kerning(-0.4)
                    .foregroundStyle(Brand.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Double-tap to rename")
            SyncStatusLine(recording: recording, badge: badge, sync: sync)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One tap puts the whole transcript on the clipboard; the glyph answers in
/// place with a check (and a tap), then goes back. The state lives with the
/// screen: a toolbar item's own state doesn't reliably redraw the bar.
private struct CopyTranscriptButton: View {
    let text: String
    @Binding var copied: Bool

    var body: some View {
        Button {
            copied = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let words = text
            DispatchQueue.global(qos: .userInitiated).async { UIPasteboard.general.string = words }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(copied ? "Transcript copied" : "Copy transcript")
    }
}

// MARK: - player

/// The player, floating on glass at the bottom: scrubber with the time
/// either side, then back 15 · play · forward 15. Text and glyphs use the
/// hierarchical styles so the glass can keep them legible over anything.
private struct PlayerBar: View {
    let player: AudioPlayerModel
    let recordingActive: Bool
    @State private var scrubProgress: Double?
    @State private var transportTick = 0

    private var canPlay: Bool { player.isAvailable && !recordingActive }

    private var displayedTime: TimeInterval {
        if let scrubProgress { return scrubProgress * player.duration }
        return player.currentTime
    }

    var body: some View {
        VStack(spacing: 4) {
            Scrubber(player: player, dragValue: $scrubProgress)
                .disabled(!canPlay)
                .opacity(canPlay ? 1 : 0.4)
            HStack {
                Text(Format.duration(displayedTime))
                Spacer()
                Text("−" + Format.duration(max(0, player.duration - displayedTime)))
            }
            .font(.figures(.caption, .medium))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            if let note {
                Text(note)
                    .font(.ui(.footnote))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
            } else {
                transport
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .glassSurface(in: GlassShape.floating(minimum: 28, fallback: Brand.radiusXL))
        .padding(.horizontal, 10)
        .padding(.bottom, 2)
        .sensoryFeedback(.impact(weight: .light), trigger: transportTick)
        .sensoryFeedback(.selection, trigger: scrubProgress != nil)
    }

    private var note: String? {
        if !player.isAvailable { return "The audio file isn't available on this iPhone." }
        if recordingActive { return "Playback is off while recording." }
        return nil
    }

    private var transport: some View {
        HStack(spacing: 44) {
            Button {
                transportTick += 1
                player.skip(by: -15)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.ui(.title3))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back 15 seconds")

            Button {
                transportTick += 1
                player.togglePlay(recordingActive: recordingActive)
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.ui(.title))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            Button {
                transportTick += 1
                player.skip(by: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.ui(.title3))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Forward 15 seconds")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .disabled(!canPlay)
    }
}

/// A thin scrubber: a quiet groove, the played part in full ink, and a knob
/// that grows under the finger. 44 pt tall to the touch without stealing
/// the page's vertical scroll.
private struct Scrubber: View {
    let player: AudioPlayerModel
    @Binding var dragValue: Double?

    var body: some View {
        GeometryReader { geo in
            let progress = fraction
            let knobSize: CGFloat = dragValue == nil ? 10 : 16
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 4)
                Capsule().fill(.primary).frame(width: max(4, geo.size.width * progress), height: 4)
                Circle()
                    .fill(.primary)
                    .frame(width: knobSize, height: knobSize)
                    .offset(x: min(max(0, geo.size.width * progress - knobSize / 2),
                                   max(0, geo.size.width - knobSize)))
                    .motion(Brand.easeFast, value: dragValue == nil)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        player.isScrubbing = true
                        dragValue = min(max(0, value.location.x / max(geo.size.width, 1)), 1)
                    }
                    .onEnded { value in
                        let target = min(max(0, value.location.x / max(geo.size.width, 1)), 1)
                        player.seek(to: target * player.duration)
                        dragValue = nil
                        player.isScrubbing = false
                    })
            .onTapGesture { location in
                let target = min(max(0, location.x / max(geo.size.width, 1)), 1)
                player.seek(to: target * player.duration)
            }
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(Format.spokenDuration(player.currentTime))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: player.skip(by: 15)
            case .decrement: player.skip(by: -15)
            @unknown default: break
            }
        }
    }

    private var fraction: Double {
        if let dragValue { return dragValue }
        guard player.duration > 0 else { return 0 }
        return min(1, player.currentTime / player.duration)
    }
}

// MARK: - sync status

private struct SyncStatusLine: View {
    let recording: Recording
    let badge: SyncBadge
    let sync: SyncManager

    var body: some View {
        if let line = statusLine {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StateRing(kind: badge.ringKind, size: 12)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                VStack(alignment: .leading, spacing: 8) {
                    Text(line)
                        .font(.ui(.subheadline))
                        .foregroundStyle(badge.isProblem ? Brand.err : Brand.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    if badge.canRetry {
                        Button("Try Again") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            sync.retry(recording.id)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .tint(Brand.ink)
                    }
                }
            }
        }
    }

    private var statusLine: String? {
        badge.sentence(
            macName: sync.macName, waitingLine: sync.waitingLine, engineAvailable: sync.engineAvailable,
            fetched: recording.transcript.map { Format.relative($0.fetchedAt) })
    }
}

// MARK: - transcript

private struct TranscriptSection: View {
    let recording: Recording
    let badge: SyncBadge
    let macName: String
    /// Plays the audio from a time in the margin; nil when it can't play.
    var onPlayFrom: ((TimeInterval) -> Void)?

    var body: some View {
        if let markdown = recording.transcript?.markdown, !markdown.isEmpty {
            transcript(markdown)
        } else if recording.transcript != nil {
            placeholder("\(macName) heard no speech in this recording.")
        } else if let parts = recording.partialTranscript {
            VStack(alignment: .leading, spacing: 14) {
                if !badge.isPartial {
                    Text(parts.earlierTryNote)
                        .font(.ui(.footnote))
                        .foregroundStyle(Brand.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                transcript(parts.markdown)
            }
        } else if recording.capture == .complete {
            placeholder("The words appear here once \(macName) has transcribed it.")
        } else {
            placeholder("No transcript.")
        }
    }

    private func transcript(_ markdown: String) -> some View {
        TranscriptView(
            blocks: TranscriptParser.parse(markdown),
            offset: { clock in
                TranscriptTimeline.offset(
                    of: clock, startedAt: recording.startedAt,
                    timeZone: TimeZone(identifier: recording.timeZoneID) ?? .current,
                    duration: recording.duration)
            },
            onPlayFrom: onPlayFrom)
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.reading(.body))
            .foregroundStyle(Brand.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What was said, set like a document: Apple New York serif, the time into
/// the audio in a Dynamic-Type–scaling leading margin (stacking cleanly at
/// AX sizes). A margin time is a button when the audio can play.
struct TranscriptView: View {
    let blocks: [TranscriptBlock]
    /// Seconds into the audio for a run's clock time, when known.
    var offset: (String) -> TimeInterval? = { _ in nil }
    var onPlayFrom: ((TimeInterval) -> Void)?

    @ScaledMetric(relativeTo: .caption) private var margin: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let times = marginTimes
        VStack(alignment: .leading, spacing: 20) {
            ForEach(visible) { block in
                switch block {
                case let .heading(text):
                    Text(verbatim: text)
                        .font(.figures(.caption))
                        .foregroundStyle(Brand.ink2)
                        .lineLimit(2)
                        .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : margin)
                        .accessibilityAddTraits(.isHeader)
                case let .run(_, source, text):
                    runView(time: times[block.id], source: source, text: text)
                case let .paragraph(text):
                    paragraphText(text)
                        .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : margin)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One element to VoiceOver; with a playable time it is a button that
    /// says "Play from 21 seconds" before the words.
    private func runView(time: MarginTime?, source: String, text: String) -> some View {
        runLayout(time: time, source: source, text: text)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func runLayout(time: MarginTime?, source: String, text: String) -> some View {
        let showSource = !Self.isMic(source)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                if time != nil || showSource {
                    HStack(spacing: 8) {
                        if let time { timeLabel(time) }
                        if showSource { sourceLabel(source) }
                    }
                }
                said(text)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    if let time { timeLabel(time) } else { Text(verbatim: " ").font(.figures(.caption)) }
                    if showSource { sourceLabel(source) }
                }
                .frame(width: margin, alignment: .leading)
                said(text)
            }
        }
    }

    @ViewBuilder
    private func timeLabel(_ time: MarginTime) -> some View {
        let label = Text(verbatim: time.label)
            .font(.figures(.caption))
            .foregroundStyle(Brand.ink3)
        if let seconds = time.seconds, let onPlayFrom {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onPlayFrom(seconds)
            } label: {
                label
                    .padding(.vertical, 8)
                    .padding(.trailing, 10)
                    .contentShape(Rectangle())
                    .padding(.vertical, -8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play from \(Format.spokenDuration(seconds))")
        } else {
            label
        }
    }

    private func sourceLabel(_ source: String) -> some View {
        Text(verbatim: source)
            .font(.ui(.caption2, .medium))
            .foregroundStyle(Brand.ink2)
    }

    private func said(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.reading(.body))
            .foregroundStyle(Brand.ink)
            .lineSpacing(6)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func paragraphText(_ text: String) -> some View {
        if text.hasPrefix("_("), text.hasSuffix(")_"), text.count > 4 {
            let inner = String(text.dropFirst(1).dropLast(1))
            Text(verbatim: inner)
                .font(.reading(.body))
                .italic()
                .foregroundStyle(Brand.ink2)
                .lineSpacing(6)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            said(text)
        }
    }

    private var visible: [TranscriptBlock] {
        let headings = blocks.filter { if case .heading = $0 { return true }; return false }.count
        guard headings <= 1 else { return blocks }
        return blocks.filter { if case .heading = $0 { return false }; return true }
    }

    struct MarginTime {
        let label: String
        let seconds: TimeInterval?
    }

    /// Time into the audio for every run that has one (`0:21`). Without it
    /// (stamped in another zone) the clock time shows, once per minute.
    private var marginTimes: [TranscriptBlock.ID: MarginTime] {
        var out: [TranscriptBlock.ID: MarginTime] = [:]
        var lastClock: String?
        for block in blocks {
            guard case let .run(time, _, _) = block else { continue }
            if let seconds = offset(time) {
                out[block.id] = MarginTime(label: Format.duration(seconds), seconds: seconds)
                lastClock = nil
            } else {
                let short = String(time.prefix(5))
                if short != lastClock { out[block.id] = MarginTime(label: short, seconds: nil) }
                lastClock = short
            }
        }
        return out
    }

    static func isMic(_ source: String) -> Bool {
        let s = source.lowercased()
        return s == "mic" || s == "microphone" || s.isEmpty
    }
}

// MARK: - details

private struct DetailsFooter: View {
    let recording: Recording
    let macName: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(Brand.hairline).frame(height: 1).padding(.bottom, 10)
            row("Recorded", recording.startedAt.formatted(date: .abbreviated, time: .shortened))
            row("Length", Format.duration(recording.duration), figures: true)
            row("Size", recording.byteCount > 0 ? Format.bytes(recording.byteCount) : "—", figures: true)
            row("Format", "AAC, 48 kHz, mono")
            if let input = recording.inputName { row("Microphone", input) }
            if let uploaded = recording.sync.uploadedAt {
                row("Sent to \(macName)", uploaded.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String, figures: Bool = false) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.ui(.footnote))
                    .foregroundStyle(Brand.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(value)
                    .font(figures ? .figures(.footnote) : .ui(.footnote))
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.ui(.footnote))
                    .foregroundStyle(Brand.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Text(value)
                    .font(figures ? .figures(.footnote) : .ui(.footnote))
                    .foregroundStyle(Brand.ink)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 5)
            .accessibilityElement(children: .combine)
        }
    }
}
