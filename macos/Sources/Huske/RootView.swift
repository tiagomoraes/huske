import HuskeKit
import SwiftUI

/// The three places in the main window. Everything else is a setting and
/// lives in the Settings window (⌘,), see `SettingsTab`.
enum Pane: String, CaseIterable, Identifiable {
    case record
    case transcripts
    case phone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .record: return "Now"
        case .transcripts: return "Transcripts"
        case .phone: return "iPhone"
        }
    }

    var symbol: String {
        switch self {
        case .record: return "waveform"
        case .transcripts: return "doc.text"
        case .phone: return "iphone"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .record: return "1"
        case .transcripts: return "2"
        case .phone: return "3"
        }
    }
}

/// The window is the system's own: a `NavigationSplitView` whose sidebar is
/// a real sidebar `List` (on macOS 26 the floating Liquid Glass panel, with
/// row heights that follow the person's sidebar size setting), and a unified
/// toolbar that carries one thing, the record control.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.screenRendering) private var screenRendering

    var body: some View {
        @Bindable var model = model
        Group {
            if model.binaryMissing {
                OnboardingView()
            } else if screenRendering {
                // ImageRenderer cannot draw the AppKit split view or toolbar;
                // offscreen renders get a drawn stand-in of the same frame.
                StaticShell { detail }
                    .overlay { CommandPaletteOverlay() }
            } else {
                NavigationSplitView {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 180, ideal: 204, max: 260)
                } detail: {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
                        .modifier(HiddenToolbarBackground())
                        .modifier(RecordToolbar())
                }
                .overlay { CommandPaletteOverlay() }
                .background { SeamlessWindowChrome() }
            }
        }
        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
        .task {
            model.settingsOpener = { openSettings() }
        }
        .sheet(isPresented: $model.recoverSheetVisible) {
            RecoverSheet()
        }
        .sheet(
            isPresented: Binding(
                get: { model.phoneSync.pairingSheetVisible },
                set: { visible in if !visible { model.phoneSync.endPairing() } })
        ) {
            PairPhoneSheet()
                .environment(model)
        }
        .sheet(
            isPresented: Binding(
                get: { model.accessibility.guideVisible },
                set: { model.accessibility.guideVisible = $0 })
        ) {
            AccessibilityGuideSheet()
                .environment(model)
        }
        // Speaker names are on but macOS hasn't allowed them: open the guide
        // once, the first time that is known (ADR 0015).
        .onChange(of: wantsCallNamesAccess, initial: true) { _, wants in
            if wants && !model.binaryMissing {
                model.accessibility.offerIfNeeded(callNamesOn: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.accessibility.refresh()
        }
        .onChange(of: model.session.snapshot?.recording) { _, recording in
            // Recording state at a glance from the Dock, matching the menu bar.
            NSApp.dockTile.badgeLabel = recording == true ? "REC" : nil
        }
        .onChange(of: model.session.isBusy) { _, busy in
            if !busy {
                NSApp.dockTile.badgeLabel = nil
            }
        }
    }

    /// The engine can name speakers, the person hasn't turned that off, and
    /// macOS hasn't allowed the read — or a call already said so.
    private var wantsCallNamesAccess: Bool {
        guard !model.accessibility.trusted else { return false }
        if model.session.snapshot?.warnings["call_names"] != nil { return true }
        let config = model.config
        return config.snapshot?.effective["call_names"] != nil && config.bool("call_names", default: true)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.pane {
        case .record: RecordView()
        case .transcripts: TranscriptsView()
        case .phone: PhoneView()
        }
    }
}

/// Keeps the unified toolbar transparent over the detail canvas so there is
/// never a mismatched grey header band or a hover colour shift across the top
/// of the window.
struct HiddenToolbarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content.toolbarBackground(.hidden, for: .windowToolbar)
        }
    }
}

/// Removes the opaque titlebar strip and its separator hairline on the host
/// `NSWindow`, matching the canvas colour behind the floating Liquid Glass
/// controls.
private struct SeamlessWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ nsView: ChromeView, context: Context) { nsView.apply() }

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = Theme.canvasNSColor
        }
    }
}

/// The window toolbar's one standing control, Record, at the detail's
/// leading edge. Whatever a pane adds (a document's controls, search) goes
/// to the trailing edge: the window shows no title, so without a flexible
/// space every item would pack in behind Record.
private struct RecordToolbar: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .navigation) { RecordControl() }
                ToolbarSpacer(.flexible)
            }
        } else {
            content.toolbar {
                ToolbarItem(placement: .navigation) { RecordControl() }
            }
        }
        #else
        content.toolbar {
            ToolbarItem(placement: .navigation) { RecordControl() }
        }
        #endif
    }
}

/// The window frame for offscreen renders: the sidebar rows and the toolbar
/// record control drawn in SwiftUI, around the real detail.
private struct StaticShell<Detail: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Pane.allCases) { pane in
                    SidebarRow(pane: pane)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                                .fill(model.pane == pane ? Theme.sidebarSelection : Color.clear))
                }
                Spacer()
                SidebarFooter()
                    .padding(.horizontal, -10)
            }
            .padding(.horizontal, 10)
            .padding(.top, 52)
            .frame(width: 204)
            .background(Theme.well)
            VStack(spacing: 0) {
                HStack {
                    RecordControl()
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
                detail
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .clipped()
            }
            .background(Theme.canvas)
        }
    }
}

// MARK: - sidebar

/// Three places and a way to Settings. No wordmark, no version, no boxes:
/// the window already says it is Huske, and the sidebar's job is to say where
/// you are. State shows only when it matters — a red dot on Now while
/// recording, a count on iPhone while recordings are on their way.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // No list selection: macOS paints a focused list's selected row with
        // a full accent fill. The row draws its own quiet pill instead, the
        // same whether the window or the list has focus; ⌘1–3 move between
        // panes from the keyboard.
        List {
            ForEach(Pane.allCases) { pane in
                SidebarListRow(pane: pane)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter()
        }
    }
}

/// A sidebar row with its pill: the row says where it goes, the pill shows
/// the place you're in and, fainter, the one under the pointer.
private struct SidebarListRow: View {
    @Environment(AppModel.self) private var model
    let pane: Pane
    @State private var hovering = false

    var body: some View {
        SidebarRow(pane: pane)
            .pointingCursor(hovering: $hovering)
            .listRowBackground(SidebarSelectionPill(selected: model.pane == pane, hovering: hovering))
    }
}

/// The place you're in: a neutral pill, inset like the system's own sidebar
/// selection, never coloured. Under the pointer, the footer's fainter wash.
struct SidebarSelectionPill: View {
    let selected: Bool
    var hovering = false

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
            .fill(selected ? Theme.sidebarSelection : (hovering ? Theme.selection.opacity(0.6) : Color.clear))
            .padding(.horizontal, 10)
            .motion(Theme.easeFast, value: selected)
            .motion(Theme.easeFast, value: hovering)
    }
}

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let pane: Pane

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(pane.title)
                Spacer(minLength: 4)
                if pane == .record, isRecording {
                    // The recording light: red while it records, dimmed
                    // while paused, like the toolbar mark.
                    Circle()
                        .fill(isPaused ? Theme.ink3 : Theme.signal)
                        .frame(width: 7, height: 7)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .motion(Theme.settle, value: isRecording)
        } icon: {
            Image(systemName: pane.symbol)
                // The place you're in takes the accent on its symbol alone,
                // like Apple's sidebars; the others stay quiet chrome.
                .foregroundStyle(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
        }
        .badge(pane == .phone ? phoneOnTheWay : 0)
        // The full height of the row, so clicks and hover land anywhere on
        // the pill, not only on the words (a row's ideal height is unchanged).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { model.pane = pane }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.pane = pane }
        .accessibilityLabel(accessibilityLabel)
        .help("\(pane.title) (⌘\(String(pane.shortcut.character)))")
    }

    private var isSelected: Bool { model.pane == pane }

    private var isRecording: Bool {
        model.session.isBusy && model.session.snapshot?.recording == true
    }

    private var isPaused: Bool {
        model.session.snapshot?.paused == true
    }

    /// iPhone recordings that have left the phone but aren't transcripts yet.
    private var phoneOnTheWay: Int {
        model.phoneSync.recordings.filter { !$0.state.isTerminal && $0.state != .unknown }.count
    }

    private var accessibilityLabel: String {
        switch pane {
        case .record where isRecording: return isPaused ? "Now, paused" : "Now, recording"
        case .phone where phoneOnTheWay > 0:
            return "iPhone, \(phoneOnTheWay) recording\(phoneOnTheWay == 1 ? "" : "s") on the way"
        default: return pane.title
        }
    }
}

/// Pinned to the sidebar's floor, set apart by space alone: Settings, and a
/// quiet note when a newer Huske.app exists.
struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let update = model.appUpdate {
                UpdateChip(release: update)
            }
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .buttonStyle(SidebarFooterButtonStyle())
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}

/// A footer action drawn like a sidebar row, so it reads as one of them.
struct SidebarFooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .labelStyle(SidebarFooterLabelStyle())
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                        .fill(
                            configuration.isPressed
                                ? Theme.selection
                                : (hovering ? Theme.selection.opacity(0.6) : Color.clear))
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                .pointingCursor(hovering: $hovering)
                .motion(Theme.easeFast, value: hovering)
        }
    }
}

private struct SidebarFooterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink2)
                .frame(width: 20)
            configuration.title
                .font(.ui(13))
                .foregroundStyle(Theme.ink)
        }
    }
}

/// A newer Huske.app exists. Deliberately quiet: it sits on the sidebar's
/// floor, never in front of a session, and it links out rather than
/// pretending the app can replace itself.
struct UpdateChip: View {
    let release: AppRelease
    @State private var hovering = false

    var body: some View {
        Link(destination: release.downloadURL ?? release.pageURL) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 14))
                    .frame(width: 20)
                Text("Huske \(release.tag) is out")
                    .font(.ui(12.5, .medium))
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                    .fill(hovering ? Theme.selection.opacity(0.6) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
        .help("Download Huske \(release.tag)")
    }
}

/// The Huske mark, drawn natively: the margin bar and three lines of a
/// page. On a tile (`tiled`) it is the app icon's face; bare, it is the
/// mark. The bar is the recording light.
struct LogoMark: View {
    var size: CGFloat = 64
    var tiled = true

    var body: some View {
        Canvas { context, canvasSize in
            let u = canvasSize.width / 64.0
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                let rect = CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 2.75 * u, style: .continuous),
                    with: .color(color))
            }
            let lines: Color
            if tiled {
                context.fill(
                    Path(
                        roundedRect: CGRect(origin: .zero, size: canvasSize),
                        cornerRadius: 14.5 * u, style: .continuous),
                    with: .color(Color(nsColor: NSColor(rgb: 0x1C1E22))))
                lines = Color(nsColor: NSColor(rgb: 0xF2F3F5))
            } else {
                lines = Theme.ink
            }
            bar(13.25, 9.5, 5.5, 44.5, Theme.signal)
            bar(23.75, 27.5, 27, 5.5, lines)
            bar(23.75, 38, 19, 5.5, lines)
            bar(23.75, 48.5, 11, 5.5, lines)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Huske")
    }
}
