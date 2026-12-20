// Recordings grouped by day, newest first — quiet day labels on the canvas,
// crisp title + tabular duration, then New York serif excerpt or state ring.

import SwiftUI
import UIKit

struct LibraryView: View {
    let library: LibraryStore
    let sync: SyncManager
    let recorder: RecorderController
    var onPairTapped: () -> Void

    @State private var pendingDelete: Recording?
    @State private var renameTarget: Recording?
    @State private var draftTitle = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sections = library.sections()
        Group {
            if sections.isEmpty {
                EmptyLibraryView(isPaired: sync.isPaired, onPairTapped: onPairTapped)
            } else {
                List {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.recordings) { recording in
                                let badge = sync.badge(for: recording)
                                // Hidden link: native push + edge-swipe back without disclosure chrome.
                                RecordingRow(
                                    recording: recording,
                                    badge: badge,
                                    onRetry: badge.canRetry ? { sync.retry(recording.id) } : nil
                                )
                                .background(NavigationLink(value: recording.id) { EmptyView() }.opacity(0))
                                .listRowBackground(Brand.canvas)
                                .listRowSeparatorTint(Brand.hairline)
                                .listRowInsets(EdgeInsets(top: 13, leading: 20, bottom: 13, trailing: 20))
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if badge.canRetry {
                                        Button("Try Again", systemImage: "arrow.clockwise") {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            sync.retry(recording.id)
                                        }
                                        .tint(Brand.ink)
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if recording.capture != .inProgress {
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            pendingDelete = recording
                                        }
                                        .tint(Brand.err)
                                    }
                                }
                                .contextMenu {
                                    if badge.canRetry {
                                        Button("Try Again", systemImage: "arrow.clockwise") {
                                            sync.retry(recording.id)
                                        }
                                    }
                                    Button("Rename", systemImage: "pencil") {
                                        draftTitle = recording.title
                                        renameTarget = recording
                                    }
                                    if recording.capture == .complete {
                                        ShareLink(item: library.audioURL(for: recording)) {
                                            Label("Share Audio", systemImage: "square.and.arrow.up")
                                        }
                                    }
                                    if recording.capture != .inProgress {
                                        Divider()
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            pendingDelete = recording
                                        }
                                    }
                                }
                            }
                        } header: {
                            SectionHeader(day: section.day, count: section.recordings.count)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .contentMargins(.bottom, 16, for: .scrollContent)
            }
        }
        .background(Brand.canvas)
        .confirmationDialog(
            pendingDelete.map { "Delete “\($0.title)”?" } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { recording in
            Button("Delete Recording", role: .destructive) {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                withAnimation(reduceMotion ? .linear(duration: 0.12) : Brand.ease) {
                    library.delete(recording.id)
                }
            }
        } message: { recording in
            Text(Format.deleteMessage(for: recording, macName: sync.macName))
        }
        .alert("Rename recording", isPresented: Binding(
            get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
        ) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let target = renameTarget {
                    if target.id == recorder.recordingID {
                        recorder.renameCurrent(to: draftTitle)
                    } else {
                        library.rename(target.id, to: draftTitle)
                    }
                }
            }
        }
    }
}

private struct SectionHeader: View {
    let day: Date
    let count: Int

    var body: some View {
        Text(Format.dayHeader(day))
            .font(.ui(.footnote, .semibold))
            .foregroundStyle(Brand.ink2)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel("\(Format.dayHeader(day)), \(count == 1 ? "1 recording" : "\(count) recordings")")
            .padding(.top, 18)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.canvas)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
    }
}

struct RecordingRow: View {
    let recording: Recording
    let badge: SyncBadge
    var onRetry: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(recording.title)
                    .font(.ui(.headline, .semibold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(recording.capture == .damaged && recording.duration == 0
                     ? "—" : Format.duration(recording.duration))
                    .font(.figures(.subheadline))
                    .foregroundStyle(Brand.ink2)
            }
            if let excerpt {
                Text("“\(excerpt)”")
                    .font(.reading(.subheadline))
                    .foregroundStyle(Brand.ink2)
                    .lineSpacing(3)
                    .lineLimit(2)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Format.clock(recording.startedAt))
                        .font(.figures(.footnote))
                        .foregroundStyle(Brand.ink2)
                    SyncBadgeView(badge: badge)
                }
            } else {
                HStack(spacing: 8) {
                    Text(Format.clock(recording.startedAt))
                        .font(.figures(.footnote))
                        .foregroundStyle(Brand.ink2)
                    SyncBadgeView(badge: badge)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .modifier(RetryAccessibilityAction(onRetry: onRetry))
    }

    private var excerpt: String? {
        guard let markdown = recording.transcript?.markdown else { return nil }
        return TranscriptParser.excerpt(markdown)
    }

    private var accessibilityText: String {
        "\(recording.title), \(Format.clock(recording.startedAt)), \(Format.spokenDuration(recording.duration)), \(badge.accessibilityLabel)"
    }
}

private struct RetryAccessibilityAction: ViewModifier {
    let onRetry: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let onRetry {
            content.accessibilityAction(named: "Try Again", onRetry)
        } else {
            content
        }
    }
}

private struct PairPromptTile: View {
    var onPairTapped: () -> Void

    var body: some View {
        Button(action: onPairTapped) {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.ui(.title3, .light))
                    .foregroundStyle(Brand.ink)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair your Mac")
                        .font(.ui(.subheadline, .semibold))
                        .foregroundStyle(Brand.ink)
                    Text("Recordings sync over local Wi-Fi and return as transcripts.")
                        .font(.ui(.footnote))
                        .foregroundStyle(Brand.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.ui(.caption, .semibold))
                    .foregroundStyle(Brand.ink3)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Brand.radiusLG, style: .continuous)
                    .fill(Brand.well))
        }
        .buttonStyle(.plain)
    }
}

private struct EmptyLibraryView: View {
    let isPaired: Bool
    var onPairTapped: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    QuietMark(size: 40)
                        .padding(.bottom, 6)
                    Text("Ready when you are")
                        .font(.ui(.title2, .semibold))
                        .kerning(-0.35)
                        .foregroundStyle(Brand.ink)
                    Text("Tap record below. Your Mac transcribes it privately, and the words come back here.")
                        .font(.ui(.body))
                        .foregroundStyle(Brand.ink2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    // App Store guideline 2.5.14 and the developer agreement
                    // (3.3.3(A)): recording others needs their awareness.
                    Text("Let people know before you record them.")
                        .font(.ui(.footnote))
                        .foregroundStyle(Brand.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                if !isPaired {
                    PairPromptTile(onPairTapped: onPairTapped)
                        .padding(.horizontal, 20)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 72)
            .padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
