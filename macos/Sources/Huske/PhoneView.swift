// iPhone pane: the paired phone, the recordings on their way, and the ones
// that already became transcripts. The protocol lives in HuskeSync; the
// hand-off to the engine in PhoneSyncCoordinator.
//
// Água parada: everything on the canvas, no boxes. Paired iPhones and
// recordings are rows between hairlines, and receiving (a setting, with its
// diagnostics) sits at the foot of the page, rising to the top only when it
// needs attention. The column starts where Now's and Transcripts' do.

import CoreImage
import CoreImage.CIFilterBuiltins
import HuskeKit
import HuskeSync
import SwiftUI

private enum PhoneMetrics {
    /// Now's and Transcripts' gutter and title inset, so the page title does
    /// not jump when you switch panes.
    static let horizontal: CGFloat = 28
    static let top: CGFloat = 14
    /// A readable column, anchored left; wider windows get canvas, not
    /// longer rows.
    static let width: CGFloat = 720
    static let rowPadding: CGFloat = 11
}

struct PhoneView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingRemoval: PairedDevice?

    var body: some View {
        let phone = model.phoneSync
        let receivingNeedsAttention = !phone.enabled || phone.reachability.tone == .problem
        PaneScroll {
            VStack(alignment: .leading, spacing: 30) {
                if !model.isDemo, model.engineReady, !phone.engineCanTakeRecordings {
                    engineNotice
                }

                // Receiving is a setting until it is the reason nothing
                // arrives: then it is the first thing on the page.
                if receivingNeedsAttention {
                    PhoneReceivingGroup()
                }

                devices(phone)
                recordings(phone)

                if !receivingNeedsAttention {
                    PhoneReceivingGroup()
                }
            }
            .frame(maxWidth: PhoneMetrics.width, alignment: .leading)
            .padding(.horizontal, PhoneMetrics.horizontal)
            .padding(.top, PhoneMetrics.top)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
        .paneTitle("iPhone", subtitle: "Recordings from your iPhone become transcripts")
        // Pairing another iPhone; the first is paired from the empty state.
        .paneToolbar(showsItems: !phone.pairedDevices.isEmpty) {
            PairPhoneButton(inToolbar: true)
        }
        .motion(Theme.ease, value: receivingNeedsAttention)
        // Looking at the pane is a reason to check now, not at the next
        // backoff step (e.g. back from System Settings › Local Network).
        .task { phone.recheckReachability() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            phone.recheckReachability()
        }
        .confirmationDialog(
            "Remove \(confirmingRemoval?.name ?? "this iPhone")?",
            isPresented: Binding(
                get: { confirmingRemoval != nil },
                set: { if !$0 { confirmingRemoval = nil } }),
            presenting: confirmingRemoval
        ) { device in
            Button("Remove", role: .destructive) {
                phone.removeDevice(device.deviceID)
            }
        } message: { device in
            Text(
                phone.supersededDeviceIDs.contains(device.deviceID)
                    ? "This looks like an earlier pairing of an iPhone that has paired again since: same name "
                        + "and model, and no contact from it after that. If so, removing it only retires the "
                        + "old key. If it is a different iPhone, that one will have to pair again."
                    : "It will stop sending recordings until you pair it again. Recordings already on this Mac stay.")
        }
    }

    // MARK: notices

    private var engineNotice: some View {
        let engine = model.binaryVersion.map { "huske \($0)" } ?? "The engine in use"
        return Notice(
            kind: .warning,
            text: "\(engine) can't transcribe iPhone recordings yet. They wait on this Mac and are "
                + "transcribed as soon as you upgrade the engine.",
            actionTitle: "Engine Settings",
            action: { model.showSettings(.engine) })
    }

    // MARK: devices

    @ViewBuilder
    private func devices(_ phone: PhoneSyncCoordinator) -> some View {
        let devices = phone.pairedDevices
        if devices.isEmpty {
            EmptyState(
                symbol: "iphone",
                title: "No iPhone paired yet",
                message: "Choose Pair iPhone, then point your iPhone's Camera at the code."
            ) {
                PairPhoneButton()
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
        } else {
            let superseded = phone.supersededDeviceIDs
            VStack(alignment: .leading, spacing: 6) {
                ListHeader("Paired")
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(devices) { device in
                        PhoneHairline()
                        PairedDeviceRow(
                            device: device,
                            connected: phone.connectedDeviceIDs.contains(device.deviceID),
                            superseded: superseded.contains(device.deviceID)
                        ) { confirmingRemoval = device }
                    }
                    PhoneHairline()
                }
            }
        }
    }

    // MARK: recordings

    @ViewBuilder
    private func recordings(_ phone: PhoneSyncCoordinator) -> some View {
        let onTheWay = phone.recordings.filter { !$0.state.isTerminal }
        let done = phone.recordings.filter { $0.state.isTerminal }
        let showDevice = phone.pairedDevices.count > 1

        // The engine is working through the inbox but no row says so (a
        // retry, a recovered part): said once, on the first header.
        let working = phone.inboxProcessRunning && !onTheWay.contains(where: { $0.state == .transcribing })

        if !onTheWay.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                header("On the way", working: working)
                recordingRows(onTheWay, phone: phone, showDevice: showDevice)
            }
        }
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                header("Recent", working: working && onTheWay.isEmpty)
                recordingRows(done, phone: phone, showDevice: showDevice)
            }
        }
        if onTheWay.isEmpty, done.isEmpty, !phone.pairedDevices.isEmpty {
            Text("Recordings you make on your iPhone show up here as they arrive, then as they're transcribed.")
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(_ title: String, working: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            ListHeader(title)
            Spacer()
            if working {
                HStack(spacing: 6) {
                    StateRing(kind: .progress(nil), size: 10)
                    Text("Transcribing")
                        .font(.ui(12))
                        .foregroundStyle(Theme.ink2)
                }
            }
        }
    }

    private func recordingRows(
        _ recordings: [PhoneSyncCoordinator.Recording], phone: PhoneSyncCoordinator, showDevice: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(recordings) { recording in
                PhoneHairline()
                PhoneRecordingRow(
                    recording: recording,
                    showDevice: showDevice,
                    canRetry: phone.engineCanTakeRecordings,
                    retrying: phone.retrying.contains(recording.id),
                    onRetry: { phone.retry(recording) }
                ) {
                    phone.revealTranscript(recording)
                }
            }
            PhoneHairline()
        }
    }
}

/// The leading column every row on the page shares: a small symbol (or a
/// state), so names and settings start on one line.
private struct PhoneRowGlyph: View {
    static let width: CGFloat = 14
    let symbol: String
    var tint: Color = Theme.ink2

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: Self.width)
            .accessibilityHidden(true)
    }
}

/// The rule between rows on the canvas.
private struct PhoneHairline: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }
}

/// The ⋯ at the end of a row: an AppKit menu live, its glyph alone in
/// offscreen renders (which draw menus as placeholders).
private struct RowMoreMenu<Items: View>: View {
    let accessibilityName: String
    @ViewBuilder var items: Items
    @Environment(\.screenRendering) private var rendering
    @State private var hovering = false

    init(_ accessibilityName: String, @ViewBuilder items: () -> Items) {
        self.accessibilityName = accessibilityName
        self.items = items()
    }

    var body: some View {
        if rendering {
            glyph
        } else {
            Menu {
                items
            } label: {
                glyph
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .pointingCursor(hovering: $hovering)
            .motion(Theme.easeFast, value: hovering)
            .help("More")
            .accessibilityLabel(accessibilityName)
        }
    }

    private var glyph: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous)
                    .fill(hovering ? Theme.selection : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous))
    }
}

/// The one primary action of the pane.
struct PairPhoneButton: View {
    @Environment(AppModel.self) private var model
    /// The toolbar's version: a plus, named for VoiceOver and the tooltip.
    var inToolbar = false

    var body: some View {
        let phone = model.phoneSync
        Group {
            if inToolbar {
                Button { phone.beginPairing() } label: {
                    Label("Pair iPhone", systemImage: "plus")
                }
            } else {
                Button("Pair iPhone") { phone.beginPairing() }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
            .disabled(!phone.enabled || !phone.isListening)
            .help(
                phone.isListening
                    ? "Show a code to scan with your iPhone"
                    : (phone.enabled ? "Receiving isn't ready yet" : "Turn on receiving first"))
    }
}

// MARK: - receiving

/// Receiving from iPhone: the switch, whether a phone can reach this Mac
/// right now (and what to do when it can't), the open-at-login offer, and
/// what travels where. Rows between hairlines, like the recordings above,
/// and the privacy promise as a footnote under them.
struct PhoneReceivingGroup: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var phone = model.phoneSync
        VStack(alignment: .leading, spacing: 6) {
            ListHeader("Receiving")
            VStack(alignment: .leading, spacing: 0) {
                PhoneHairline()
                Toggle(isOn: $phone.enabled) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        PhoneRowGlyph(symbol: "dot.radiowaves.left.and.right")
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Receive recordings from iPhone")
                                .font(.ui(13, .medium))
                                .foregroundStyle(Theme.ink)
                            Text("Over your local network, and peer-to-peer Wi-Fi when you're away from it.")
                                .font(.ui(12))
                                .foregroundStyle(Theme.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .toggleStyle(.trailingSwitch)
                .padding(.vertical, PhoneMetrics.rowPadding)
                .padding(.horizontal, 2)

                PhoneHairline()
                reachability(phone)
                    .padding(.vertical, PhoneMetrics.rowPadding)
                    .padding(.horizontal, 2)

                if phone.shouldOfferOpenAtLogin {
                    PhoneHairline()
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        PhoneRowGlyph(symbol: "power")
                            .dimsWhenDisabled()
                        LoginOfferRow()
                    }
                    // Opening at login is for receiving: with receiving off
                    // the offer waits, dimmed, until it is on again.
                    .disabled(!phone.enabled)
                    .padding(.vertical, PhoneMetrics.rowPadding)
                    .padding(.horizontal, 2)
                }
                PhoneHairline()
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                PhoneRowGlyph(symbol: "lock", tint: Theme.ink3)
                Text(
                    "Recordings go straight from your iPhone to this Mac, encrypted with a key only "
                        + "your paired iPhone holds. No cloud, no account."
                )
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
            .padding(.horizontal, 2)
        }
    }

    /// Can a paired iPhone reach this Mac right now, and if not, why and what
    /// to do. The words come from `PhoneReachability` (HuskeKit); the tools
    /// for a bug report wait in the row's ⋯ menu.
    private func reachability(_ phone: PhoneSyncCoordinator) -> some View {
        let line = phone.reachability
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 12) {
                // In the glyph column, so the words line up with every
                // other row's.
                Circle()
                    .fill(Self.color(for: line.tone))
                    .frame(width: 7, height: 7)
                    .frame(width: PhoneRowGlyph.width)
                    .accessibilityHidden(true)
                Text(line.text)
                    .font(.ui(13, .medium))
                    .foregroundStyle(line.tone == .problem ? Theme.err : Theme.ink)
                    .textSelection(.enabled)
                Spacer(minLength: 12)
                RowMoreMenu("More for receiving") {
                    Button("Copy Details") { phone.copyDiagnostics() }
                        .help("Copy what Huske knows about receiving from your iPhone, with its recent log")
                    Button("Show Log") { phone.showLog() }
                        .help("Show the sync log in the Finder")
                }
            }
            if let detail = line.detail {
                Text(detail)
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.leading, PhoneRowGlyph.width + 12)
            }
        }
    }

    /// Green = reachable, ink = getting there by itself, err = it will not
    /// get there without something changing, faint = off.
    private static func color(for tone: PhoneReachability.Tone) -> Color {
        switch tone {
        case .ok: return Theme.ok
        case .working: return Theme.ink2
        case .problem: return Theme.err
        case .off: return Theme.ink3
        }
    }
}

/// "Open Huske at login so your iPhone can always reach this Mac." An offer
/// the user takes or turns down, never switched on for them, and gone for
/// good once it is on or they said no.
struct LoginOfferRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let phone = model.phoneSync
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Open Huske at login so your iPhone can always reach this Mac")
                    .font(.ui(13, .medium))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your iPhone can only send recordings while Huske is running.")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .dimsWhenDisabled()
            HStack(spacing: 8) {
                Button("Open at Login") { phone.acceptOpenAtLogin() }
                    .buttonStyle(SecondaryButtonStyle())
                Button("No Thanks") { phone.declineOpenAtLogin() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if let error = model.loginItemError {
                Text(error)
                    .font(.ui(12))
                    .foregroundStyle(Theme.err)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - rows

/// A paired iPhone, a row like the recordings under it: its name, when it
/// paired, and on the right whether it is here right now.
struct PairedDeviceRow: View {
    let device: PairedDevice
    /// It has a connection open right now.
    var connected = false
    /// Looks like an earlier pairing of a phone that has paired again since
    /// (`PhoneContact.supersededPairings`): said so, next to Remove.
    var superseded = false
    let onRemove: () -> Void
    @Environment(\.screenRendering) private var rendering

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(superseded ? Theme.ink3 : Theme.ink2)
                .frame(width: PhoneRowGlyph.width)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name ?? "iPhone")
                    .font(.ui(13, .medium))
                    .foregroundStyle(superseded ? Theme.ink2 : Theme.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            // "2 minutes ago" goes stale by itself; the offscreen renderer
            // cannot host a timeline.
            if rendering {
                contact(now: Date())
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    contact(now: context.date)
                }
            }
            if superseded {
                Button("Remove", action: onRemove)
                    .buttonStyle(SecondaryButtonStyle(size: .small))
                    .help("Remove this earlier pairing")
            } else {
                RowMoreMenu("More for \(device.name ?? "this iPhone")") {
                    Button("Remove iPhone…", role: .destructive, action: onRemove)
                }
            }
        }
        .padding(.vertical, PhoneMetrics.rowPadding)
        .padding(.horizontal, 2)
        .help(device.model ?? "")
        .accessibilityElement(children: .contain)
    }

    private var subtitle: String {
        if superseded {
            return "An earlier pairing, unused since this iPhone paired again"
        }
        // `model` is the hardware identifier ("iPhone17,1"): for the
        // tooltip, not the line.
        if let pairedAt = device.pairedAt {
            return "Paired \(pairedAt.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return "Paired"
    }

    /// "Connected", "Last seen 2 minutes ago", "Never connected".
    private func contact(now: Date) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(connected ? Theme.ok : Theme.ink3.opacity(0.7))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(PhoneContact.line(lastSeen: device.lastSeenAt, connected: connected, now: now))
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink2)
                .monospacedDigit()
        }
    }
}

/// One recording from an iPhone: a ring for where it is, its title and
/// length, and on the right what is happening to it, or the way to it.
struct PhoneRecordingRow: View {
    let recording: PhoneSyncCoordinator.Recording
    var showDevice = false
    var canRetry = false
    var retrying = false
    var onRetry: () -> Void = {}
    let onReveal: () -> Void

    var body: some View {
        // Words on the left, the state and its actions centred on the right,
        // as in the paired-iPhone rows: a button never stretches the row.
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                glyph
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.ui(13, .medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if recording.durationSeconds > 0 {
                            Text(Self.length(recording.durationSeconds))
                                .font(.figures(12.5))
                                .foregroundStyle(Theme.ink3)
                                .fixedSize()
                        }
                    }
                    if let (line, isReason) = secondLine {
                        Text(line)
                            .font(.ui(12))
                            .foregroundStyle(isReason ? Theme.ink2 : Theme.ink3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.vertical, PhoneMetrics.rowPadding)
        .padding(.horizontal, 2)
        .help(help)
        .contextMenu {
            if let report = failureReport {
                Button("Copy Details") { Self.copy(report) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Where it is. A failure gets the plain exclamation mark, not a red
    /// ring, which would read as the record symbol.
    @ViewBuilder
    private var glyph: some View {
        if recording.state == .failed {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 13, weight: .regular))
                // Partly transcribed is something to read, not an alarm.
                .foregroundStyle(recording.isPartlyTranscribed ? Theme.ink2 : Theme.err)
                .frame(width: PhoneRowGlyph.width, height: PhoneRowGlyph.width)
                .accessibilityLabel(recording.isPartlyTranscribed ? "Partly transcribed" : "Failed")
        } else {
            StateRing(kind: ring, size: 12)
                .frame(width: PhoneRowGlyph.width, height: PhoneRowGlyph.width)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        HStack(alignment: .center, spacing: 10) {
            if let status {
                Text(status)
                    .font(.ui(12.5))
                    // Partly transcribed is something to read, not an alarm.
                    .foregroundStyle(
                        recording.state == .failed && !recording.isPartlyTranscribed ? Theme.err : Theme.ink2)
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text(Self.when(recording.startedAt))
                    .font(.figures(12.5))
                    .foregroundStyle(Theme.ink3)
                    .lineLimit(1)
            }
            // What was transcribed can be opened, also when that is only
            // part of the recording.
            if recording.state == .transcribed || recording.isPartlyTranscribed,
                !recording.transcripts.isEmpty
            {
                Button("Open", action: onReveal)
                    .buttonStyle(SecondaryButtonStyle(size: .small))
                    .help(recording.isPartlyTranscribed ? "Show the parts that were transcribed" : "Show the transcript")
            }
            if recording.state == .failed, canRetry {
                Button(retrying ? "Retrying…" : "Try Again", action: onRetry)
                    .buttonStyle(SecondaryButtonStyle(size: .small))
                    .disabled(retrying)
                    .help("Transcribe this recording again")
            }
            if let report = failureReport {
                RowMoreMenu("More for \(title)") {
                    Button("Copy Details") { Self.copy(report) }
                        .help("Copy what went wrong, for a bug report")
                }
            }
        }
        .fixedSize()
    }

    private var title: String {
        recording.title.isEmpty ? "Untitled recording" : recording.title
    }

    /// The device and the day, for the tooltip (and the second line when
    /// more than one iPhone is paired).
    private var meta: String {
        [recording.deviceName, recording.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The engine's own words for a failure: kept out of the row, where they
    /// read as noise, but in its tooltip and behind Copy Details.
    private var rawFailure: String? {
        guard recording.state == .failed, let detail = recording.detail, !detail.isEmpty else { return nil }
        return detail
    }

    private var help: String {
        [rawFailure, meta].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// What Copy Details puts on the pasteboard: which recording, and what
    /// the engine said.
    private var failureReport: String? {
        guard let rawFailure else { return nil }
        return [title, meta, rawFailure].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// What went wrong, why it waits, or which iPhone it came from.
    private var secondLine: (String, Bool)? {
        let detail: String?
        switch recording.state {
        case .failed:
            return (Self.failureSentence(
                detail: recording.detail, partly: recording.isPartlyTranscribed, canRetry: canRetry), true)
        case .received: detail = recording.detail
        case .queued: detail = recording.detail.flatMap { $0.hasPrefix("Will retry") ? $0 : nil }
        default: detail = nil
        }
        if let detail, !detail.isEmpty { return (detail, true) }
        return showDevice && !recording.deviceName.isEmpty ? (recording.deviceName, false) : nil
    }

    /// A failure in plain words: what went wrong, then what to do. The raw
    /// engine text ("afconvert could not decode audio.m4a …") stays in the
    /// tooltip and Copy Details.
    static func failureSentence(detail: String?, partly: Bool, canRetry: Bool) -> String {
        let raw = (detail ?? "").lowercased()
        let what: String
        if partly {
            what = "Some parts of this recording couldn't be transcribed."
        } else if raw.contains("audio file is missing") || raw.contains("no such file") {
            // Retrying cannot bring a file back.
            return "The audio for this recording is missing on this Mac. Send it again from your iPhone, "
                + "or record it again."
        } else if raw.hasPrefix("couldn't retry") {
            // The engine turned the retry down; another click would too.
            return "Huske couldn't transcribe this recording, and the engine turned down a retry. "
                + "Copy the details for a bug report."
        } else if raw.contains("decode") || raw.contains("codec") || raw.contains("afconvert") {
            what = "Huske couldn't read this recording's audio."
        } else {
            what = "Huske couldn't transcribe this recording."
        }
        return canRetry
            ? "\(what) Try again, or copy the details for a bug report."
            : "\(what) Copy the details for a bug report."
    }

    /// Plain words for where it is; a finished recording needs none.
    private var status: String? {
        switch recording.state {
        case .receiving:
            // Nothing is arriving: the Mac holds part of it and waits.
            if recording.stalled == true { return "Waiting for your iPhone" }
            if let progress = recording.progress { return "Arriving, \(Int(progress * 100))%" }
            return "Arriving"
        case .received: return "Received"
        case .queued: return "Waiting to transcribe"
        case .transcribing:
            if let progress = recording.progress { return "Transcribing, \(Int(progress * 100))%" }
            return "Transcribing"
        case .transcribed: return nil
        case .failed:
            // "Partly transcribed · 2 of 3 parts" when some of it made it.
            return PhoneRecordingWords.failed(partsDone: recording.partsDone, partsTotal: recording.partsTotal)
        case .unknown: return "Checking"
        }
    }

    private var ring: StateRing.Kind {
        switch recording.state {
        case .receiving where recording.stalled == true: return .held
        case .receiving, .transcribing: return .progress(recording.progress)
        case .received, .queued: return .held
        case .transcribed: return .done
        case .failed: return .failed
        case .unknown: return .waiting
        }
    }

    /// "1 min", "14 min", "1 h 12 min": a length to read, not a timecode.
    static func length(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(max(total, 1)) s" }
        let minutes = Int((Double(total) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// "10:02" today, "Yesterday", "Dec 3" before that.
    static func when(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// MARK: - pairing sheet

struct PairPhoneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    @State private var copied = false

    var body: some View {
        let phone = model.phoneSync
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(phone.pairedFromInvite == nil ? "Pair your iPhone" : "Paired")
                    .font(.ui(20, .semibold))
                    .kerning(-0.3)
                    .foregroundStyle(Theme.ink)
                Text("Open the Camera on your iPhone and point it at this code.")
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .opacity(phone.pairedFromInvite == nil ? 1 : 0)
            }
            .padding(.top, 28)
            .padding(.bottom, 22)

            if let invite = phone.activeInvite {
                qrBlock(invite: invite, paired: phone.pairedFromInvite != nil)
                statusLine(invite: invite, paired: phone.pairedFromInvite)
                    .padding(.horizontal, 28)
                    .padding(.top, 18)
            }

            if phone.pairedFromInvite == nil {
                Text(
                    "The code works once and expires after 10 minutes. Huske on your iPhone can scan it "
                        + "too, or take the link from your clipboard."
                )
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 36)
                .padding(.top, 16)
            }

            HStack(spacing: 10) {
                if phone.pairedFromInvite == nil {
                    Button(copied ? "Copied" : "Copy Link") {
                        guard let invite = phone.activeInvite else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(invite.url.absoluteString, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            copied = false
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(phone.activeInvite == nil)
                    .help("Paste it on your iPhone through Universal Clipboard")
                }
                Spacer()
                Button(phone.pairedFromInvite != nil ? "Done" : "Cancel") {
                    phone.endPairing()
                }
                .buttonStyle(
                    phone.pairedFromInvite != nil
                        ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle())
                )
                .keyboardShortcut(phone.pairedFromInvite != nil ? .defaultAction : .cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
        }
        .frame(width: 430)
        .motion(Theme.ease, value: phone.pairedFromInvite != nil)
    }

    @ViewBuilder
    private func qrBlock(invite: PairingInvite, paired: Bool) -> some View {
        if paired {
            // The code's job is done: a tick takes its place, and the sheet
            // closes up around it.
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64, weight: .regular))
                .foregroundStyle(Theme.ok)
                .padding(.vertical, 8)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
                .accessibilityHidden(true)
        } else {
            QRCodeView(text: invite.url.absoluteString)
                .frame(width: 216, height: 216)
                .padding(14)
                .background(
                    // Scanners want dark modules on light paper, in dark mode too.
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
                )
                .transition(.opacity)
                .accessibilityLabel("Pairing QR code")
        }
    }

    @ViewBuilder
    private func statusLine(invite: PairingInvite, paired: PairedDevice?) -> some View {
        if let paired {
            VStack(spacing: 16) {
                Text("\(paired.name ?? "Your iPhone") can send recordings to this Mac.")
                    .font(.ui(13.5, .medium))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                // The moment it matters: this iPhone can only reach the Mac
                // while Huske runs. Offered, never switched on for them.
                if model.phoneSync.shouldOfferOpenAtLogin {
                    VStack(alignment: .leading, spacing: 14) {
                        PhoneHairline()
                        LoginOfferRow()
                    }
                }
            }
        } else if rendering {
            waitingRow(remaining: invite.expiresAt.timeIntervalSinceNow)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                waitingRow(remaining: invite.expiresAt.timeIntervalSince(context.date))
            }
        }
    }

    @ViewBuilder
    private func waitingRow(remaining: TimeInterval) -> some View {
        if remaining <= 0 {
            HStack(spacing: 10) {
                Text("This code expired.")
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
                Button("Show a New Code") { model.phoneSync.renewInvite() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        } else {
            HStack(spacing: 8) {
                PhonePulseDot(color: Theme.info)
                Text("Waiting for your iPhone")
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
                Text("·")
                    .foregroundStyle(Theme.ink3)
                Text("expires in \(Self.countdown(remaining))")
                    .font(.figures(13))
                    .foregroundStyle(Theme.ink3)
            }
        }
    }

    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// A small dot that breathes while something is waiting on the other side.
/// Still under Reduce Motion and in offscreen renders.
struct PhonePulseDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.screenRendering) private var rendering
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .opacity(dim ? 0.35 : 1)
            .onAppear {
                guard !reduceMotion, !rendering else { return }
                withMotion(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
            .accessibilityHidden(true)
    }
}

/// A QR code drawn pixel-exact: CoreImage makes one pixel per module and
/// SwiftUI scales it up with interpolation off, so edges stay crisp at any
/// size and on any display scale.
struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
        } else {
            Image(systemName: "qrcode")
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .foregroundStyle(Theme.ink3)
        }
    }

    static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext(options: [.useSoftwareRenderer: false])
            .createCGImage(output, from: output.extent)
    }
}
