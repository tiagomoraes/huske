import SwiftUI
import UIKit

struct RootView: View {
    @Bindable var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack(path: $app.path) {
            LibraryView(library: app.library, sync: app.sync, recorder: app.recorder) {
                app.showingMac = true
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HomeHeader(sync: app.sync) { app.showingMac = true }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                RecorderPanel(recorder: app.recorder, sync: app.sync)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                RecordingDetailView(recordingID: id, library: app.library, sync: app.sync, recorder: app.recorder)
            }
        }
        .background(Brand.canvas.ignoresSafeArea())
        .sheet(isPresented: $app.showingMac, onDismiss: {
            if app.pairingState != .working {
                app.pendingInvite = nil
                app.pairingState = .idle
            }
            app.pairingMessage = nil
            app.pairingSuccessMessage = nil
        }) {
            MacSettingsView(app: app)
        }
        .alert(
            app.recorder.problem?.title ?? "",
            isPresented: Binding(
                get: { app.recorder.problem != nil },
                set: { if !$0 { app.recorder.problem = nil } }),
            presenting: app.recorder.problem
        ) { problem in
            if problem == .microphoneDenied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Not Now", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { problem in
            Text(problem.message)
        }
        .onOpenURL { app.handle(url: $0) }
        .onChange(of: scenePhase) { _, phase in
            app.sync.scenePhaseChanged(isActive: phase == .active)
        }
    }
}

/// Top header: the Huske mark + title on the left, and a floating Liquid Glass
/// Mac status pill on the right. Stacks cleanly at Accessibility Dynamic Type.
private struct HomeHeader: View {
    let sync: SyncManager
    var onMacTapped: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    brandTitle
                    macPill
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    brandTitle
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    macPill
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background {
            LinearGradient(
                stops: [
                    .init(color: Brand.canvas, location: 0),
                    .init(color: Brand.canvas.opacity(0.95), location: 0.78),
                    .init(color: Brand.canvas.opacity(0), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom)
            .ignoresSafeArea(edges: .top)
        }
    }

    private var brandTitle: some View {
        HStack(spacing: 9) {
            LogoMark()
                .frame(width: 22, height: 22)
            Text("Huske")
                .font(.ui(.title2, .semibold))
                .kerning(-0.4)
                .foregroundStyle(Brand.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Huske")
        .accessibilityAddTraits(.isHeader)
    }

    private var macPill: some View {
        Button(action: onMacTapped) {
            HStack(spacing: 7) {
                if sync.isPaired {
                    LinkGlyph(state: sync.link, isBusy: sync.isRunning)
                    Text(sync.link.headline ?? sync.macName)
                        .lineLimit(1)
                } else {
                    Image(systemName: "laptopcomputer")
                        .imageScale(.small)
                    Text("Pair Mac")
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.ui(.caption2, .semibold))
                    .foregroundStyle(Brand.ink3)
            }
            .font(.ui(.footnote, .medium))
            .foregroundStyle(pillForeground)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .glassCapsule(interactive: true)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
    }

    private var pillForeground: Color {
        guard sync.isPaired else { return Brand.ink }
        return sync.link.needsSettings || sync.link.needsPairing ? Brand.err : Brand.ink
    }

    private var accessibilityText: String {
        guard sync.isPaired else { return "Pair your Mac" }
        return "\(sync.link.accessibilityLabel(macName: sync.macName)). Mac settings"
    }
}
