// The "Mac" screen: pair (scan / paste / Camera link), confirm a pairing, or
// manage the paired Mac (link status, last sync, Sync Now, Copy Details,
// Forget). Built from borderless soft wells and authorial Capsule buttons.

import AppIntents
import HuskeSync
import SwiftUI
import UIKit

struct MacSettingsView: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    Group {
                        if let invite = app.pendingInvite {
                            ConfirmPairingView(app: app, invite: invite)
                        } else if app.sync.isPaired {
                            PairedMacView(app: app)
                        } else {
                            UnpairedView(app: app)
                        }
                    }
                    PolicyLinks()
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 36)
                .motion(Brand.ease, value: app.pendingInvite)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Brand.canvas.ignoresSafeArea())
            .navigationTitle("Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .font(.ui(.body, .semibold))
                }
            }
        }
        .presentationBackground(Brand.canvas)
        .tint(Brand.ink)
    }
}

// MARK: - unpaired

private struct UnpairedView: View {
    let app: AppModel
    @State private var scanning = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Brand.ink2)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                Text("Send recordings to your Mac")
                    .font(.ui(.title2, .semibold))
                    .kerning(-0.35)
                    .foregroundStyle(Brand.ink)
                Text("Huske on your Mac transcribes what you record here. Pair once; recordings then sync over your local network — never the cloud.")
                    .font(.ui(.body))
                    .foregroundStyle(Brand.ink2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: AppLinks.site) {
                    (Text("Get Huske for Mac at huske.tiagomoraes.cloud\u{00A0}")
                        .underline(differentiateWithoutColor)
                     + Text(Image(systemName: "arrow.up.right"))
                        .font(.ui(.caption2, .semibold)))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .font(.ui(.subheadline, .medium))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)

            WellGroup(padding: 16, cornerRadius: Brand.radiusLG) {
                VStack(alignment: .leading, spacing: 14) {
                    StepRow(number: 1, text: "On your Mac, open Huske › iPhone › Pair iPhone.")
                    StepRow(number: 2, text: "Scan the code it shows, or copy the link and paste it here.")
                }
            }

            VStack(spacing: 12) {
                Button {
                    scanning = true
                } label: {
                    Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    app.pastePairingLink()
                } label: {
                    Label("Paste Pairing Link", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            if let message = app.pairingMessage {
                NoticeBanner(text: message, tone: .error)
            }

            Text("You can also point the iPhone Camera at the code.")
                .font(.ui(.footnote))
                .foregroundStyle(Brand.ink2)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .sheet(isPresented: $scanning) {
            QRScannerSheet { payload in app.receivePairingText(payload) }
        }
    }
}

/// The privacy policy and support pages, reachable whether or not a Mac is
/// paired (App Store guideline 5.1.1(i)).
private struct PolicyLinks: View {
    var body: some View {
        HStack(spacing: 24) {
            Link("Privacy Policy", destination: AppLinks.privacy)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            Link("Support", destination: AppLinks.support)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .font(.ui(.footnote))
        .foregroundStyle(Brand.ink2)
        .frame(maxWidth: .infinity, alignment: .center)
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

// MARK: - confirm

private struct ConfirmPairingView: View {
    let app: AppModel
    let invite: PairingInvite

    private var macName: String { app.sync.name(forMacID: invite.macID, fallback: invite.macName) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Brand.ink2)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                Text("Pair with \(macName)")
                    .font(.ui(.title2, .semibold))
                    .kerning(-0.35)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Recordings from this iPhone will be sent to this Mac over your local network and transcribed there.")
                    .font(.ui(.body))
                    .foregroundStyle(Brand.ink2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)

            if let message = app.pairingMessage {
                NoticeBanner(text: message, tone: .error)
            }

            if let current = app.sync.pairedMac, current.macID != invite.macID {
                NoticeBanner(
                    text: "This replaces \(app.sync.displayName(of: current)). Recordings not yet transcribed will go to \(macName) instead.",
                    tone: .warn)
            }

            switch app.pairingState {
            case .idle:
                VStack(spacing: 12) {
                    Button("Pair") { app.confirmPairing() }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Cancel") { app.cancelPairing() }
                        .buttonStyle(SecondaryButtonStyle())
                }
            case .working:
                HStack(spacing: 12) {
                    ProgressView().tint(Brand.ink)
                    Text("Connecting to \(macName)…")
                        .font(.ui(.body))
                        .foregroundStyle(Brand.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            case let .finished(message):
                NoticeBanner(text: message, tone: .warn)
                Button("Done") { app.finishPairingFlow() }
                    .buttonStyle(PrimaryButtonStyle())
            }

            Text("Recordings travel straight to this Mac, encrypted with a key only these two devices hold.")
                .font(.ui(.footnote))
                .foregroundStyle(Brand.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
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
        VStack(alignment: .leading, spacing: 22) {
            if let message = app.pairingMessage {
                NoticeBanner(text: message, tone: .error)
            }
            if let banner = app.pairingSuccessMessage {
                NoticeBanner(text: banner, tone: .ok)
            }

            WellGroup(padding: 0, cornerRadius: Brand.radiusLG) {
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        Image(systemName: "laptopcomputer")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Brand.ink)
                            .frame(width: 40)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sync.macName)
                                .font(.ui(.title3, .semibold))
                                .kerning(-0.2)
                                .foregroundStyle(Brand.ink)
                                .lineLimit(2)
                            LinkStatusLine(state: sync.link, isBusy: sync.isRunning)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    divider
                    MacNameRow(sync: sync)
                    divider
                    InfoRow(label: "Last sync", value: sync.lastSyncAt.map { Format.relative($0) } ?? "Never")
                    divider
                    InfoRow(label: "Waiting to send", value: pendingUploadText)
                    divider
                    InfoRow(label: "Transcription", value: transcriptionText)
                    divider
                    InfoRow(label: "Paired", value: sync.pairedMac.map { $0.pairedAt.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                }
            }
            .padding(.top, 8)

            if sync.link.isBlocked, let why = sync.link.explanation(macName: sync.macName) {
                NoticeBanner(text: why, tone: .warn)
                if sync.link.needsSettings {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                } else if sync.link.needsPairing {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            } else if !sync.hasConfirmedPairing {
                NoticeBanner(text: "Waiting for \(sync.macName) to confirm the pairing — keep Huske open on your Mac.", tone: .info)
            } else if let error = sync.lastError {
                NoticeBanner(text: error, tone: .warn)
            } else if showsSearchHelp, sync.link.isLooking,
                      let why = sync.link.explanation(macName: sync.macName) {
                NoticeBanner(text: why, tone: .info)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                sync.syncNow(.manual)
            } label: {
                HStack(spacing: 10) {
                    if sync.isRunning {
                        ProgressView().tint(Brand.canvas)
                        Text(activityText)
                    } else {
                        Text("Sync Now")
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(sync.isRunning)

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("This iPhone")
                    .padding(.leading, 4)

                WellGroup(padding: 0, cornerRadius: Brand.radiusLG) {
                    DeviceNameRow(sync: sync)
                }

                WellGroup(padding: 16, cornerRadius: Brand.radiusLG) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Record without opening Huske")
                            .font(.ui(.subheadline, .semibold))
                            .foregroundStyle(Brand.ink)
                        Text("In Settings › Action Button, choose Controls, then Huske Record. One press starts a recording; the next stops and saves it. Siri and Shortcuts can also start recordings and read transcripts.")
                            .font(.ui(.footnote))
                            .foregroundStyle(Brand.ink2)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                ShortcutsLink()
                    .shortcutsLinkStyle(.automatic)
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 12) {
                CopyDetailsButton(sync: sync)

                Button(role: .destructive) {
                    confirmingForget = true
                } label: {
                    Text("Forget this Mac")
                }
                .buttonStyle(SecondaryButtonStyle(tint: Brand.err))
                .confirmationDialog("Forget \(sync.macName)?", isPresented: $confirmingForget, titleVisibility: .visible) {
                    Button("Forget this Mac", role: .destructive) { app.forgetMac() }
                } message: {
                    Text("Recordings stay on this iPhone but stop syncing. To pair again, make a new code on your Mac.")
                }
            }

            Text("Recordings go straight to \(sync.macName) over your Wi-Fi, or directly when the two are near each other — never through a cloud.")
                .font(.ui(.footnote))
                .foregroundStyle(Brand.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $scanning) {
            QRScannerSheet { payload in app.receivePairingText(payload) }
        }
        .task(id: sync.link.isLooking) {
            showsSearchHelp = false
            guard sync.link.isLooking else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showsSearchHelp = true }
        }
    }

    private var divider: some View {
        Rectangle().fill(Brand.hairline).frame(height: 1).padding(.leading, 16)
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
        VStack(alignment: .leading, spacing: 8) {
            Button {
                let report = sync.diagnosticsReport()
                copied = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                DispatchQueue.global(qos: .userInitiated).async {
                    UIPasteboard.general.string = report
                }
            } label: {
                Label(copied ? "Details Copied" : "Copy Sync Details", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(SecondaryButtonStyle(tint: copied ? Brand.ok : Brand.ink))
            .motion(Brand.easeFast, value: copied)
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }

            Text("What sync did lately, for when something isn't working. No recordings, transcripts or names.")
                .font(.ui(.footnote))
                .foregroundStyle(Brand.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What this iPhone calls the paired Mac, edited in place. Preserves the
/// right-aligned TextField and accessibilityLabel for UI tests.
private struct MacNameRow: View {
    let sync: SyncManager
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text("Name")
                    .font(.ui(.subheadline))
                    .foregroundStyle(Brand.ink2)
                Spacer(minLength: 12)
                TextField(
                    "",
                    text: Binding(get: { sync.macNickname }, set: { sync.macNickname = $0 }),
                    prompt: Text(sync.macOwnName ?? "Mac").foregroundStyle(Brand.ink2)
                )
                .font(.ui(.subheadline))
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .focused($editing)
                .accessibilityLabel("Name for this Mac")
                .accessibilityHint("Only this iPhone uses it. Leave it empty to use the Mac's own name.")
                Image(systemName: "pencil")
                    .font(.ui(.footnote, .medium))
                    .foregroundStyle(editing ? Brand.ink : Brand.ink3)
                    .accessibilityHidden(true)
            }
            if let own = sync.macOwnName, sync.macName != own {
                Text("Calls itself “\(own)”")
                    .font(.ui(.footnote))
                    .foregroundStyle(Brand.ink2)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture { editing = true }
    }
}

/// What your Mac calls this iPhone, matching `MacNameRow`'s tap-to-focus feel.
private struct DeviceNameRow: View {
    let sync: SyncManager
    @FocusState private var editing: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Name shown on your Mac")
                    .font(.ui(.footnote))
                    .foregroundStyle(Brand.ink2)
                TextField("iPhone", text: Binding(get: { sync.deviceName }, set: { sync.deviceName = $0 }))
                    .font(.ui(.body))
                    .foregroundStyle(Brand.ink)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .focused($editing)
            }
            Spacer(minLength: 8)
            Image(systemName: "pencil")
                .font(.ui(.footnote, .medium))
                .foregroundStyle(editing ? Brand.ink : Brand.ink3)
                .accessibilityHidden(true)
        }
        .padding(16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture { editing = true }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.ui(.subheadline))
                .foregroundStyle(Brand.ink2)
            Spacer(minLength: 12)
            Text(value)
                .font(.figures(.subheadline))
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
