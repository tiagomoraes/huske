import SwiftUI
import UIKit

struct RootView: View {
    @Bindable var app: AppModel
    @State private var query = ""
    @State private var searching = false
    /// The recording deck is open (true) or folded into the mini transport.
    @State private var deckExpanded = true
    @Namespace private var macTransition
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private var recording: Bool { app.recorder.phase.isActive }

    var body: some View {
        NavigationStack(path: $app.path) {
            LibraryView(
                library: app.library, sync: app.sync, recorder: app.recorder, query: query,
                inlineSubtitle: LiquidGlass.isAvailable ? nil : subtitle,
                onUserScroll: { if recording, deckExpanded { foldDeck() } }
            ) {
                app.showingMac = true
            }
            // The system's own bar: a large title, and on iOS 26 a subtitle
            // that says where recordings go. No logo, no name: the icon says
            // it is Huske.
            .navigationTitle("Recordings")
            .navigationBarTitleDisplayMode(.large)
            .navigationSubtitleIfAvailable(subtitle)
            .searchable(text: $query, isPresented: $searching, prompt: "Titles and what was said")
            .minimizedSearch()
            // iOS 26: search, the shutter and the Mac sit in the system's
            // bottom toolbar while idle. Recording, the open deck covers it;
            // folded, the mini transport sits above search and the Mac.
            .libraryToolbar(showsShutter: !recording, isHidden: recording && deckExpanded && !searching) {
                RecordButton(isRecording: false) {
                    Task { await app.recorder.start() }
                }
                .disabled(app.recorder.isStarting)
            } trailing: {
                MacButton(sync: app.sync) { app.showingMac = true }
                    .matchedTransitionSource(id: MacButton.transitionID, in: macTransition)
            }
            .bottomBar {
                if recording {
                    RecorderPanel(recorder: app.recorder, expanded: $deckExpanded)
                } else if !LiquidGlass.isAvailable {
                    idleBarBeforeGlass
                }
            }
            .motion(Brand.fold, value: recording)
            .navigationDestination(for: String.self) { id in
                RecordingDetailView(recordingID: id, library: app.library, sync: app.sync, recorder: app.recorder)
            }
        }
        .onChange(of: recording) { _, isRecording in
            if isRecording { deckExpanded = !demoFoldsDeck }
        }
        #if DEBUG
        .task {
            guard let text = app.demo.searchText else { return }
            try? await Task.sleep(for: .milliseconds(700))
            searching = true
            query = text
        }
        #endif
        .onChange(of: searching) { _, isSearching in
            if isSearching, recording { foldDeck() }
        }
        .sensoryFeedback(trigger: app.recorder.phase) { old, new in
            switch (old, new) {
            case (.idle, .recording): return .start
            case (_, .idle): return .stop
            case (.recording, .paused), (.paused, .recording): return .impact(weight: .light)
            default: return nil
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
                .modifier(ZoomFromMacButton(namespace: macTransition))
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

    private var demoFoldsDeck: Bool {
        #if DEBUG
        return app.demo.foldsDeck
        #else
        return false
        #endif
    }

    private func foldDeck() {
        withAnimation(Brand.fold) { deckExpanded = false }
    }

    /// iOS 18–25: the shutter and the Mac on the system bar material.
    private var idleBarBeforeGlass: some View {
        HStack {
            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            RecordButton(isRecording: false) {
                Task { await app.recorder.start() }
            }
            .disabled(app.recorder.isStarting)
            MacButton(sync: app.sync) { app.showingMac = true }
                .floatingGlassButton()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle().fill(Brand.hairline).frame(height: 0.5)
        }
    }

    /// Where recordings go, in a few words under the title. The system draws
    /// the subtitle as plain secondary text; the Mac button carries the dot.
    private var subtitle: Text {
        let sync = app.sync
        if recording {
            return Text(sync.isPaired ? "Recording · syncs when you stop" : "Recording")
        }
        guard sync.isPaired else { return Text("Recordings stay on this iPhone") }
        if let headline = sync.link.headline { return Text(headline) }
        return Text("Syncs to \(sync.macName)")
    }
}

/// The sheet grows out of the Mac button on iOS 26, as system sheets do
/// from the bar item that opened them.
private struct ZoomFromMacButton: ViewModifier {
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if LiquidGlass.isAvailable {
            content.navigationTransition(.zoom(sourceID: MacButton.transitionID, in: namespace))
        } else {
            content
        }
    }
}

/// The paired Mac, round on glass at the trailing end of the bottom bar
/// (the toolbar's glass on iOS 26, `floatingGlassButton` before),
/// with one dot for its state: spruce when it is in reach, crimson when it
/// needs you. Nothing when it is just away.
private struct MacButton: View {
    static let transitionID = "mac"

    let sync: SyncManager
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "laptopcomputer")
                .font(.ui(.body, .medium))
                .frame(width: 24, height: 24)
                .overlay(alignment: .topTrailing) {
                    if let dotColor {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                            .offset(x: 4, y: -3)
                    }
                }
        }
        .accessibilityLabel(accessibilityText)
    }

    private var dotColor: Color? {
        guard sync.isPaired else { return nil }
        if sync.link.needsSettings || sync.link.needsPairing { return Brand.err }
        switch sync.link {
        case .visible, .connecting, .connected: return Brand.ok
        default: return nil
        }
    }

    private var accessibilityText: String {
        guard sync.isPaired else { return "Pair your Mac" }
        return "\(sync.link.accessibilityLabel(macName: sync.macName)). Mac settings"
    }
}
