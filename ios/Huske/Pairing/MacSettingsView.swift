// The "Mac" sheet: pair (scan / paste / Camera link), confirm a pairing, or
// manage the paired Mac (link status, last sync, Sync Now, Copy Details,
// Forget). A native grouped Form on the sheet's own material: medium height
// for the paired Mac at a glance, large for pairing.

import AppIntents
import HuskeSync
import SwiftUI
import UIKit

struct MacSettingsView: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent

    init(app: AppModel) {
        self.app = app
        _detent = State(initialValue: Self.detent(for: app))
    }

    /// The paired Mac reads at a glance in half a screen; pairing needs room.
    private static func detent(for app: AppModel) -> PresentationDetent {
        app.pendingInvite == nil && app.sync.isPaired ? .medium : .large
    }

    var body: some View {
        NavigationStack {
            Form {
                if let invite = app.pendingInvite {
                    ConfirmPairingView(app: app, invite: invite)
                } else if app.sync.isPaired {
                    PairedMacView(app: app)
                } else {
                    UnpairedView(app: app)
                }
                PolicyLinks()
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .motion(Brand.ease, value: app.pendingInvite)
            .navigationTitle("Mac")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton { dismiss() }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: app.pendingInvite) { _, invite in
            if invite != nil { detent = .large }
        }
        .onChange(of: app.sync.isPaired) { _, paired in
            if !paired { detent = .large }
        }
    }
}

/// A section's header in sentence case, as written.
private struct Header: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).textCase(nil) }
}

/// The opening of a sheet state: a quiet glyph, a title, a sentence.
private struct Intro<Footer: View>: View {
    let symbol: String
    let title: String
    let text: String
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Brand.ink2)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .font(.ui(.title3, .semibold))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.ui(.subheadline))
                .foregroundStyle(Brand.ink2)
                .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .padding(.vertical, 6)
    }
}

extension Intro where Footer == EmptyView {
    init(symbol: String, title: String, text: String) {
        self.init(symbol: symbol, title: title, text: text) { EmptyView() }
    }
}

// MARK: - unpaired

private struct UnpairedView: View {
    let app: AppModel
    @State private var scanning = false

    var body: some View {
        Section {
            Intro(
                symbol: "laptopcomputer.and.iphone",
                title: "Send recordings to your Mac",
                text: "Huske on your Mac transcribes what you record here. Pair once; recordings then sync over your local network — never the cloud.")
        }

        if let message = app.pairingMessage {
            Section { NoticeRow(text: message, tone: .error) }
        }

        Section {
            StepRow(number: 1, text: "On your Mac, open Huske › iPhone › Pair iPhone.")
            StepRow(number: 2, text: "Scan the code it shows, or copy the link and paste it here.")
        } header: {
            Header("How to pair")
        }

        Section {
            // Modifiers go on rows: on a Section, a List repeats them per row.
            Button {
                scanning = true
            } label: {
                Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
            }
            .sheet(isPresented: $scanning) {
                QRScannerSheet { payload in app.receivePairingText(payload) }
            }
            Button {
                app.pastePairingLink()
            } label: {
                Label("Paste Pairing Link", systemImage: "doc.on.clipboard")
            }
        } footer: {
            Text("You can also point the iPhone Camera at the code.")
        }

        Section {
            Link(destination: AppLinks.site) {
                LabeledContent("Get Huske for Mac") {
                    Image(systemName: "arrow.up.right")
                        .font(.ui(.footnote, .semibold))
                        .foregroundStyle(Brand.ink3)
                }
                .foregroundStyle(Color.accentColor)
            }
        } footer: {
            Text("huske.tiagomoraes.cloud")
        }
    }
}

private struct StepRow: View {
    let number: Int
    let text: String
    @ScaledMetric(relativeTo: .caption) private var badgeSize: CGFloat = 22

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.figures(.caption, .semibold))
                .foregroundStyle(Brand.ink2)
                .frame(width: badgeSize, height: badgeSize)
                .background(Circle().fill(Brand.selection))
            Text(text)
                .font(.ui(.subheadline))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The privacy policy and support pages, reachable whether or not a Mac is
/// paired (App Store guideline 5.1.1(i)).
private struct PolicyLinks: View {
    var body: some View {
        Section {
            Link("Privacy Policy", destination: AppLinks.privacy)
            Link("Support", destination: AppLinks.support)
        }
    }
}

// MARK: - confirm

private struct ConfirmPairingView: View {
    let app: AppModel
    let invite: PairingInvite

    private var macName: String { app.sync.name(forMacID: invite.macID, fallback: invite.macName) }

    var body: some View {
        Section {
            Intro(
                symbol: "laptopcomputer",
                title: "Pair with \(macName)",
                text: "Recordings from this iPhone will be sent to this Mac over your local network and transcribed there.")
        }

        if app.pairingMessage != nil || replacing != nil {
            Section {
                if let message = app.pairingMessage {
                    NoticeRow(text: message, tone: .error)
                }
                if let replacing {
                    NoticeRow(
                        text: "This replaces \(replacing). Recordings not yet transcribed will go to \(macName) instead.",
                        tone: .warn)
                }
            }
        }

        Section {
            switch app.pairingState {
            case .idle:
                Button { app.confirmPairing() } label: {
                    Text("Pair").fontWeight(.semibold)
                }
                Button("Cancel") { app.cancelPairing() }
            case .working:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting to \(macName)…")
                        .foregroundStyle(Brand.ink2)
                }
            case let .finished(message):
                NoticeRow(text: message, tone: .warn)
                Button("Done") { app.finishPairingFlow() }
            }
        } footer: {
            Text("Recordings travel straight to this Mac, encrypted with a key only these two devices hold.")
        }
    }

    private var replacing: String? {
        guard let current = app.sync.pairedMac, current.macID != invite.macID else { return nil }
        return app.sync.displayName(of: current)
    }
}

// MARK: - paired

private struct PairedMacView: View {
    let app: AppModel
    @State private var confirmingForget = false
    @State private var scanning = false
    @State private var showsSearchHelp = false
    @Environment(\.openURL) private var openURL

    private var sync: SyncManager { app.sync }

    var body: some View {
        if app.pairingMessage != nil || app.pairingSuccessMessage != nil {
            Section {
                if let message = app.pairingMessage {
                    NoticeRow(text: message, tone: .error)
                }
                if let banner = app.pairingSuccessMessage {
                    NoticeRow(text: banner, tone: .ok)
                }
            }
        }

        Section {
            HStack(spacing: 14) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(sync.macName)
                        .font(.ui(.title3, .semibold))
                        .foregroundStyle(Brand.ink)
                        .lineLimit(2)
                    LinkStatusLine(state: sync.link, isBusy: sync.isRunning)
                }
            }
            .padding(.vertical, 4)
            // Modifiers go on rows: on a Section, a List repeats them per row.
            .task(id: sync.link.isLooking) {
                showsSearchHelp = false
                guard sync.link.isLooking else { return }
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { showsSearchHelp = true }
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                sync.syncNow(.manual)
            } label: {
                HStack(spacing: 10) {
                    if sync.isRunning {
                        ProgressView()
                        Text(activityText).foregroundStyle(Brand.ink2)
                    } else {
                        Text("Sync Now")
                    }
                }
            }
            .disabled(sync.isRunning)
        }

        if let notice {
            Section {
                NoticeRow(text: notice.text, tone: notice.tone)
                if sync.link.isBlocked, sync.link.needsSettings {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } else if sync.link.isBlocked, sync.link.needsPairing {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
                    }
                    .sheet(isPresented: $scanning) {
                        QRScannerSheet { payload in app.receivePairingText(payload) }
                    }
                }
            }
        }

        Section {
            MacNameRow(sync: sync)
            LabeledContent("Last sync", value: sync.lastSyncAt.map { Format.relative($0) } ?? "Never")
            LabeledContent("Waiting to send", value: pendingUploadText)
            LabeledContent("Transcription", value: transcriptionText)
            LabeledContent("Paired", value: sync.pairedMac.map { $0.pairedAt.formatted(date: .abbreviated, time: .omitted) } ?? "—")
        }

        Section {
            DeviceNameRow(sync: sync)
        } header: {
            Header("This iPhone")
        }

        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Record without opening Huske")
                    .font(.ui(.subheadline, .semibold))
                    .foregroundStyle(Brand.ink)
                Text("In Settings › Action Button, choose Controls, then Huske Record. One press starts a recording; the next stops and saves it. Siri and Shortcuts can also start recordings and read transcripts.")
                    .font(.ui(.footnote))
                    .foregroundStyle(Brand.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            ShortcutsLink()
                .shortcutsLinkStyle(.automatic)
                .frame(maxWidth: .infinity)
        }

        Section {
            CopyDetailsButton(sync: sync)
        } footer: {
            Text("What sync did lately, for when something isn't working. No recordings, transcripts or names.")
        }

        Section {
            Button("Forget this Mac", role: .destructive) {
                confirmingForget = true
            }
            .foregroundStyle(Brand.err)
            // The question comes from the button that asked it.
            .confirmationDialog("Forget \(sync.macName)?", isPresented: $confirmingForget, titleVisibility: .visible) {
                Button("Forget this Mac", role: .destructive) { app.forgetMac() }
            } message: {
                Text("Recordings stay on this iPhone but stop syncing. To pair again, make a new code on your Mac.")
            }
        } footer: {
            Text("Recordings go straight to \(sync.macName) over your Wi-Fi, or directly when the two are near each other — never through a cloud.")
        }
    }

    /// At most one thing to say about the link, most urgent first.
    private var notice: (text: String, tone: NoticeBanner.Tone)? {
        if sync.link.isBlocked, let why = sync.link.explanation(macName: sync.macName) {
            return (why, .warn)
        }
        if !sync.hasConfirmedPairing {
            return ("Waiting for \(sync.macName) to confirm the pairing — keep Huske open on your Mac.", .info)
        }
        if let error = sync.lastError { return (error, .warn) }
        if showsSearchHelp, sync.link.isLooking, let why = sync.link.explanation(macName: sync.macName) {
            return (why, .info)
        }
        return nil
    }

    private var pendingUploadText: String {
        switch sync.pendingUploadCount {
        case 0: return "None"
        case 1: return "1 recording"
        case let count: return "\(count) recordings"
        }
    }

    private var transcriptionText: String {
        switch sync.engineAvailable {
        case true?: return "Ready"
        case false?: return "Not set up on Mac"
        case nil: return "—"
        }
    }

    private var activityText: String {
        if sync.link == .searching { return "Looking for \(sync.macName)…" }
        switch sync.activity {
        case .connecting: return "Connecting…"
        case let .uploading(_, fraction): return "Sending \(Int(fraction * 100))%"
        case .checking: return "Checking transcripts…"
        case .idle: return "Syncing…"
        }
    }
}

private struct CopyDetailsButton: View {
    let sync: SyncManager
    @State private var copied = false

    var body: some View {
        Button {
            let report = sync.diagnosticsReport()
            copied = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            DispatchQueue.global(qos: .userInitiated).async {
                UIPasteboard.general.string = report
            }
        } label: {
            Label(copied ? "Details Copied" : "Copy Sync Details", systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// What this iPhone calls the paired Mac, edited in place. Keeps the
/// right-aligned field and its accessibility label for the UI tests.
private struct MacNameRow: View {
    let sync: SyncManager
    @FocusState private var editing: Bool

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                TextField(
                    "",
                    text: Binding(get: { sync.macNickname }, set: { sync.macNickname = $0 }),
                    prompt: Text(sync.macOwnName ?? "Mac")
                )
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .focused($editing)
                .accessibilityLabel("Name for this Mac")
                .accessibilityHint("Only this iPhone uses it. Leave it empty to use the Mac's own name.")
                if let own = sync.macOwnName, sync.macName != own {
                    Text("Calls itself “\(own)”")
                        .font(.ui(.footnote))
                        .foregroundStyle(Brand.ink2)
                        .lineLimit(1)
                }
            }
        } label: {
            Text("Name")
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = true }
    }
}

/// What your Mac calls this iPhone, edited in place like `MacNameRow`.
private struct DeviceNameRow: View {
    let sync: SyncManager
    @FocusState private var editing: Bool

    var body: some View {
        LabeledContent {
            TextField("iPhone", text: Binding(get: { sync.deviceName }, set: { sync.deviceName = $0 }))
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .focused($editing)
                .accessibilityLabel("Name shown on your Mac")
        } label: {
            Text("Name on your Mac")
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = true }
    }
}
