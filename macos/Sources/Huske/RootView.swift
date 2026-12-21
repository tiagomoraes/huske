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
/// toolbar that each pane fills: its title, its controls, and Record last.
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
                    // The canvas is the content's ground, not the window's:
                    // it runs under the toolbar, whose glass and scroll edge
                    // are the system's, while the sidebar and title bar keep
                    // the system's own material.
                    // Each pane brings the toolbar (PaneToolbar.swift): its
                    // own controls, then Record at the trailing edge.
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
                }
                .overlay { CommandPaletteOverlay() }
            }
        }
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
                    .padding(.bottom, -10)
            }
            .padding(.horizontal, 10)
            .padding(.top, 52)
            .frame(width: 204)
            .background(Theme.well)
            detail
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
                .padding(.top, 52)
                // The toolbar as the window draws it: the pane's title at the
                // leading edge, Record at the trailing one.
                .overlayPreferenceValue(PaneTitleKey.self, alignment: .top) { pane in
                    HStack(spacing: 12) {
                        if let pane {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pane.title)
                                    .font(.ui(15, .semibold))
                                    .foregroundStyle(Theme.ink)
                                if !pane.subtitle.isEmpty {
                                    Text(pane.subtitle)
                                        .font(.ui(11))
                                        .foregroundStyle(Theme.ink2)
                                }
                            }
                        }
                        Spacer()
                        RecordControl()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                }
                .background(Theme.canvas)
        }
    }
}

// MARK: - sidebar

/// Three places. No wordmark, no version, no boxes, and no Settings (it is
/// ⌘, and the app menu, as in every Mac app): the window already says it is
/// Huske, and the sidebar's job is to say where you are. State shows only
/// when it matters — a red dot on Now while recording, a count on iPhone
/// while recordings are on their way. The dot is the sidebar's one colour.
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
///
/// Selection is contrast only, as in Linear: at rest the words and the
/// symbol are `ink2`; under the pointer and selected both are `ink`. The
/// weight, the symbol's variant and width never change, and nothing is
/// tinted. A hand-drawn pill rather than `List(selection:)`, which paints a
/// focused list's row solid in the accent.
private struct SidebarListRow: View {
    @Environment(AppModel.self) private var model
    let pane: Pane
    @State private var hovering = false

    var body: some View {
        SidebarRow(pane: pane, hovering: hovering)
            .pointingCursor(hovering: $hovering)
            .listRowBackground(SidebarSelectionPill(selected: model.pane == pane, hovering: hovering))
    }
}

/// The place you're in: a neutral pill (`sidebarSelection`), inset like the
/// system's own sidebar selection, never coloured. Under the pointer, the
/// same wash at 60%.
struct SidebarSelectionPill: View {
    let selected: Bool
    var hovering = false
    /// In a window behind others the pill fades, as the system's does.
    @WindowActive private var windowActive

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
            .fill(selected
                ? Theme.sidebarSelection.opacity(windowActive ? 1 : 0.6)
                : (hovering ? Theme.selection.opacity(0.6) : Color.clear))
            .padding(.horizontal, 10)
            .motion(Theme.easeFast, value: selected)
            .motion(Theme.easeFast, value: hovering)
    }
}

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let pane: Pane
    var hovering = false

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(pane.title)
                    .foregroundStyle(ink)
                Spacer(minLength: 4)
                if pane == .record, light != .off {
                    // The recording light: red while it records, dimmed
                    // while paused, as on the Dock icon.
                    Circle()
                        .fill(light == .dimmed ? Theme.ink3 : Theme.signal)
                        .frame(width: 7, height: 7)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .motion(Theme.settle, value: light)
        } icon: {
            // The words' colour, always, so macOS 27's accent-tinted sidebar
            // symbols don't apply: the symbol never changes on its own.
            Image(systemName: pane.symbol)
                .foregroundStyle(ink)
        }
        .motion(Theme.easeFast, value: isSelected || hovering)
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

    /// `ink2` at rest, `ink` under the pointer and where you are.
    private var ink: Color { isSelected || hovering ? Theme.ink : Theme.ink2 }

    private var light: RecordingLight {
        RecordingLight(busy: model.session.isBusy, snapshot: model.session.snapshot)
    }

    /// iPhone recordings that have left the phone but aren't transcripts yet.
    private var phoneOnTheWay: Int {
        model.phoneSync.recordings.filter { !$0.state.isTerminal && $0.state != .unknown }.count
    }

    private var accessibilityLabel: String {
        switch pane {
        case .record where light != .off: return light == .dimmed ? "Now, paused" : "Now, recording"
        case .phone where phoneOnTheWay > 0:
            return "iPhone, \(phoneOnTheWay) recording\(phoneOnTheWay == 1 ? "" : "s") on the way"
        default: return pane.title
        }
    }
}

/// The sidebar's floor: Settings, always in reach where a Mac app keeps it
/// (⌘, alone is invisible), and above it a quiet note when a newer
/// Huske.app exists.
struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let update = model.appUpdate {
                UpdateChip(release: update)
            }
            SidebarSettingsRow()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}

/// Settings drawn like a sidebar row and by the rows' rule: `ink2` at rest,
/// `ink` and the faint pill under the pointer, never the accent.
struct SidebarSettingsRow: View {
    @State private var hovering = false

    var body: some View {
        SettingsLink {
            HStack(spacing: 7) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .frame(width: 20)
                Text("Settings")
                    .font(.ui(13))
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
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
        .help("Settings (⌘,)")
    }
}

/// A newer Huske.app exists. Deliberately quiet: it sits on the sidebar's
/// floor, never in front of a session, and it links out rather than
/// pretending the app can replace itself. It follows the rows' rule: `ink2`
/// at rest, `ink` and the faint pill under the pointer, never the accent.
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
                    .font(.ui(12.5))
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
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
