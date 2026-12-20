// Huske's visual language, "Água parada" (still water). DESIGN.md at the repo
// root is the source of truth and these names match its tokens.
//
// A cool near-white canvas, ink in three steps, and one signal red that
// means "recording" and nothing else. Selection, focus and switches use the
// person's own macOS accent colour. Content sits on wells, not in bordered
// boxes. Glass belongs to controls (Glass.swift), never to content.

import AppKit
import SwiftUI

enum Theme {
    // MARK: surfaces

    /// The window's ground.
    static let canvas = dynamic(light: 0xFCFCFD, dark: 0x111316)
    /// A soft group on the canvas: cards, setting groups, the dictionary.
    static let well = dynamic(light: 0xF2F3F5, dark: 0x1A1D21)
    /// Something lifted off a well: a chip, a stand-in control.
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x24272C)
    /// Where people type: fields and consoles, one step off the well.
    static let field = dynamic(light: 0xFFFFFF, dark: 0x111316)
    /// The only line in the system: row separators and field edges.
    static let hairline = dynamic(light: 0xE6E8EB, dark: 0x2A2E34)
    /// A selected row or a hovered one, by opacity: a neutral wash of ink.
    static let selection = dynamic(light: 0x1C1E22, dark: 0xF2F3F5, alpha: 0.075, darkAlpha: 0.085)

    // MARK: ink

    /// Text that matters.
    static let ink = dynamic(light: 0x1C1E22, dark: 0xF2F3F5)
    /// Secondary text: explanations, meta, labels beside values (6:1).
    static let ink2 = dynamic(light: 0x5C6068, dark: 0xA3A8B0)
    /// Tertiary marks: timecodes in a margin, hints, disabled (3:1, never
    /// the only place something essential is said).
    static let ink3 = dynamic(light: 0x8E929A, dark: 0x6E737B)

    // MARK: signal and accent

    /// The recording light. Red means "recording" and nothing else.
    static let signal = dynamic(light: 0xE0452B, dark: 0xFF5B40)
    static let onSignal = Color.white
    /// The person's macOS accent colour: selection, focus, switches, links.
    static let accent = Color.accentColor
    static let onAccent = Color.white

    // MARK: states (each one reads at 4.5:1 or better on the canvas)

    static let ok = dynamic(light: 0x2B7A52, dark: 0x5BC48F)
    static let warn = dynamic(light: 0x96600F, dark: 0xE3A64F)
    /// Crimson, a different red from the signal: an error is not a recording.
    static let err = dynamic(light: 0xC8283E, dark: 0xFF6F7D)
    static let info = dynamic(light: 0x3B6EA8, dark: 0x7FA8D9)

    // MARK: geometry (concentric: an inner radius is the outer minus its inset)

    static let radiusXS: CGFloat = 4
    static let radiusSM: CGFloat = 6
    static let radiusMD: CGFloat = 8
    static let radiusLG: CGFloat = 14

    // MARK: motion (ease-out quint; 160 / 240 / 420 ms)

    /// Hover and press.
    static let easeFast = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.16)
    /// State changes inside a view.
    static let ease = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
    /// Something arriving or settling: a transcript line, a pane.
    static let settle = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
    /// One shape becoming another (the record disc into the transport).
    static let morph = Animation.smooth(duration: 0.42)

    // MARK: helpers

    private static func dynamic(
        light: UInt32, dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil
    ) -> Color {
        Color(
            nsColor: NSColor(
                name: nil,
                dynamicProvider: { appearance in
                    let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    return NSColor(rgb: isDark ? dark : light)
                        .withAlphaComponent(isDark ? (darkAlpha ?? alpha) : alpha)
                }))
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

extension View {
    /// An animation that honours Reduce Motion: with it on, the change still
    /// happens, as a short crossfade instead of movement.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .linear(duration: 0.12) : animation, value: value)
    }
}

// MARK: - shared chrome

/// A soft group on the canvas: a well, no border. Content groups are told
/// apart by space and by the well itself, never by a box drawn around them.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    /// Stretch to the row's height — for cards side by side in an HStack
    /// that is `fixedSize(vertical:)`, so their bottoms line up.
    var fillsHeight = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(
                maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil,
                alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous)
                    .fill(Theme.well)
            )
    }
}

/// A group's title: sentence case, the interface face, one weight step up.
struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.ui(13, .semibold))
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A state, in plain words beside one small glyph — never a pill. Live
/// states (`pulsing`) get a filled dot that breathes; a resting state
/// (faint colour) gets a hollow ring. Text is sentence case.
struct StatusPill: View {
    let text: String
    let color: Color
    var pulsing = false
    /// Slightly smaller type for tight spots.
    var compact = false

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resting: Bool { color == Theme.ink3 || color == Theme.ink2 }

    var body: some View {
        HStack(spacing: compact ? 6 : 7) {
            Group {
                if resting {
                    Circle().strokeBorder(Theme.ink3, lineWidth: 1.25)
                } else {
                    Circle().fill(color)
                        .padding(1)
                        .opacity(pulsing && !reduceMotion ? (pulse ? 1.0 : 0.35) : 1.0)
                        .animation(
                            pulsing && !reduceMotion
                                ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                                : .default,
                            value: pulse
                        )
                        .onAppear { pulse = true }
                }
            }
            .frame(width: compact ? 7 : 8, height: compact ? 7 : 8)
            Text(Self.sentenceCase(text))
                .font(.ui(compact ? 12.5 : 13.5, .medium))
                .foregroundStyle(resting ? Theme.ink2 : Theme.ink)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    /// "recording" → "Recording"; leaves "Receiving 42%" and "iPhone" alone.
    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        if text.hasPrefix("iP") { return text }
        return first.uppercased() + text.dropFirst()
    }
}

/// The state ring (shared with the iPhone app): a small circle that fills as
/// a recording moves through the pipeline. Hairline = waiting, ink2 = held,
/// ink arc = work happening now (proportional when known), check = done,
/// crimson ring = failed.
struct StateRing: View {
    enum Kind: Equatable {
        case waiting
        case held
        case progress(Double?)
        case done
        case failed
    }

    let kind: Kind
    var size: CGFloat = 11

    var body: some View {
        ZStack {
            switch kind {
            case .waiting:
                Circle().strokeBorder(Theme.ink3, lineWidth: 1.25)
            case .held:
                Circle().strokeBorder(Theme.ink2, lineWidth: 1.25)
            case .progress(let fraction):
                Circle().strokeBorder(Theme.ink3.opacity(0.6), lineWidth: 1.25)
                Circle()
                    .trim(from: 0, to: fraction.map { max(0.06, min($0, 1)) } ?? 0.28)
                    .stroke(Theme.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1)
            case .done:
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.8, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
            case .failed:
                Circle().strokeBorder(Theme.err, lineWidth: 1.25)
                Circle().fill(Theme.err).frame(width: size * 0.3, height: size * 0.3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A pane's title, set in the content (the toolbar carries no title): large,
/// calm, and the first thing read. In the Settings window the tab already
/// names the page, so only the explanation and the actions remain.
struct PaneHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.settingsEmbedded) private var embedded

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: embedded ? .center : .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if !embedded {
                    Text(title)
                        .font(.ui(24, .semibold))
                        .kerning(-0.35)
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.ui(13))
                        .foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        // Just under the toolbar in the main window; a little more air under
        // the Settings window's tab bar.
        .padding(.top, embedded ? 20 : 14)
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - buttons (the system's own, one vocabulary everywhere)

/// The one action a view is for: the system's prominent button in the
/// person's accent colour. On macOS 26 that is the Liquid Glass capsule.
struct PrimaryButtonStyle: PrimitiveButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        SystemButton(configuration: configuration, kind: .primary, size: size)
    }
}

/// Everything else a view offers: the system's bordered button.
struct SecondaryButtonStyle: PrimitiveButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        SystemButton(configuration: configuration, kind: .secondary, size: size)
    }
}

/// Start and confirm-stop: the prominent button lit with the signal red.
/// Reserved for recording, the one meaning red has.
struct StopButtonStyle: PrimitiveButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        SystemButton(configuration: configuration, kind: .record, size: size)
    }
}

private struct SystemButton: View {
    enum Kind { case primary, secondary, record }

    let configuration: PrimitiveButtonStyleConfiguration
    let kind: Kind
    let size: ControlSizeVariant
    /// ImageRenderer draws AppKit buttons as placeholders, so the offscreen
    /// renderer gets a drawn capsule in the same place.
    @Environment(\.screenRendering) private var rendering
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if rendering {
            standIn
        } else {
            switch kind {
            case .primary:
                Button(configuration).buttonStyle(.borderedProminent).controlSize(size.controlSize)
            case .secondary:
                Button(configuration).buttonStyle(.bordered).controlSize(size.controlSize)
            case .record:
                Button(configuration).buttonStyle(.borderedProminent).tint(Theme.signal)
                    .controlSize(size.controlSize)
            }
        }
    }

    private var standIn: some View {
        configuration.label
            .font(.ui(size.fontSize, kind == .secondary ? .regular : .medium))
            .foregroundStyle(kind == .secondary ? Theme.ink : Color.white)
            .padding(.horizontal, size.hPad)
            .padding(.vertical, size.vPad)
            .background(Capsule().fill(fill))
            .opacity(isEnabled ? 1 : 0.45)
    }

    private var fill: Color {
        switch kind {
        case .primary: return Theme.accent
        case .secondary: return Theme.selection
        case .record: return Theme.signal
        }
    }
}

/// A runtime choice between two button styles (SwiftUI's `buttonStyle`
/// takes one concrete type, and a ternary needs both branches to agree).
struct AnyButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: PrimitiveButtonStyle>(_ style: S) {
        make = { configuration in AnyView(style.makeBody(configuration: configuration)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}

/// An inline action in running text ("Open transcripts folder"): accent
/// text that underlines on hover, with the pointing hand of a link.
struct LinkButtonStyle: ButtonStyle {
    var fontSize: CGFloat = 12
    var tint: Color = Theme.accent
    /// Hover colour; nil means the tint itself, underlined.
    var hoverTint: Color?

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(
            configuration: configuration, fontSize: fontSize, tint: tint, hoverTint: hoverTint)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let fontSize: CGFloat
        let tint: Color
        let hoverTint: Color?
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let color = hovering ? (hoverTint ?? tint) : tint
            configuration.label
                .font(.ui(fontSize, .medium))
                .foregroundStyle(color)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(color.opacity(0.5))
                        .frame(height: 1)
                        .opacity(hovering ? 1 : 0)
                        .offset(y: 1.5)
                }
                .opacity(isEnabled ? 1 : 0.45)
                .pointingCursor(hovering: $hovering)
                .animation(Theme.easeFast, value: hovering)
        }
    }
}

/// Every on/off setting: the words on the left, the switch pinned to the
/// row's trailing edge. AppKit's own `.switch` style hugs its label, so each
/// switch in a card used to land wherever its subtitle happened to end.
struct TrailingSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.screenRendering) private var rendering

        var body: some View {
            HStack(alignment: .center, spacing: 16) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The switch below carries the label for VoiceOver.
                    .accessibilityHidden(true)
                if rendering {
                    SwitchStandIn(isOn: configuration.isOn)
                } else {
                    Toggle(isOn: configuration.$isOn) { configuration.label }
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }
}

extension ToggleStyle where Self == TrailingSwitchStyle {
    static var trailingSwitch: TrailingSwitchStyle { TrailingSwitchStyle() }
}

/// A hairline between rows in a list card: inset to the text on the left
/// and to the card's padding on the right, never touching the card's edge.
struct RowDivider: View {
    var leading: CGFloat = 16
    var trailing: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .padding(.leading, leading)
            .padding(.trailing, trailing)
    }
}

enum ControlSizeVariant {
    case regular, large, small

    var fontSize: CGFloat {
        switch self {
        case .small: return 12
        case .regular: return 13
        case .large: return 15
        }
    }

    var hPad: CGFloat {
        switch self {
        case .small: return 10
        case .regular: return 14
        case .large: return 24
        }
    }

    var vPad: CGFloat {
        switch self {
        case .small: return 4
        case .regular: return 6
        case .large: return 11
        }
    }

    var controlSize: ControlSize {
        switch self {
        case .small: return .small
        case .regular: return .regular
        case .large: return .large
        }
    }
}

extension View {
    /// Tabular figures for timers and dB readouts.
    func meterFigure(size: CGFloat = 12, weight: Font.Weight = .medium) -> some View {
        font(.figures(size, weight))
    }

    /// Pointing-hand cursor over clickable custom controls. Pass a binding to
    /// also receive hover — tracked by AppKit, so it stays correct while
    /// scrolling and is never blocked by overlays (unlike `.onHover`).
    func pointingCursor(hovering: Binding<Bool>? = nil) -> some View {
        modifier(PointerHoverModifier(hovering: hovering, pointingHand: true))
    }

    /// Hover tracking with the arrow cursor kept: for native-feeling chrome
    /// (sidebar rows, toolbar controls) where a pointing hand would be wrong.
    func hoverTracking(_ hovering: Binding<Bool>) -> some View {
        modifier(PointerHoverModifier(hovering: hovering, pointingHand: false))
    }
}

private struct PointerHoverModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    /// ImageRenderer draws AppKit-backed views as placeholders, so the
    /// offscreen screen renderer must not mount the tracking overlay.
    @Environment(\.screenRendering) private var screenRendering
    let hovering: Binding<Bool>?
    let pointingHand: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if !screenRendering {
                PointerHoverView(
                    enabled: isEnabled,
                    pointingHand: pointingHand,
                    onHover: hovering.map { binding in
                        { binding.wrappedValue = $0 }
                    }
                )
                .allowsHitTesting(false)
            }
        }
    }
}

/// AppKit cursor rects instead of NSCursor.push()/pop(): SwiftUI re-renders
/// reset the cursor and unbalance the push stack (flaky hover); a cursor rect
/// is stateless — AppKit swaps the cursor on enter/exit, including during
/// scrolling and view updates. Hover uses an NSTrackingArea on the same view
/// for the same reason.
private struct PointerHoverView: NSViewRepresentable {
    let enabled: Bool
    let pointingHand: Bool
    let onHover: ((Bool) -> Void)?

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.apply(enabled: enabled, pointingHand: pointingHand, onHover: onHover)
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.apply(enabled: enabled, pointingHand: pointingHand, onHover: onHover)
    }

    final class TrackingView: NSView {
        private var enabled = true
        private var pointingHand = true
        private var onHover: ((Bool) -> Void)?
        private var inside = false

        /// The overlay is informational only (cursor + hover tracking). It
        /// must never intercept events, or clicks and SwiftUI's own hover
        /// tracking on the control underneath break.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func apply(enabled: Bool, pointingHand: Bool, onHover: ((Bool) -> Void)?) {
            self.onHover = onHover
            if pointingHand != self.pointingHand {
                self.pointingHand = pointingHand
                window?.invalidateCursorRects(for: self)
            }
            guard enabled != self.enabled else { return }
            self.enabled = enabled
            window?.invalidateCursorRects(for: self)
            if !enabled, inside {
                inside = false
                onHover?(false)
            }
        }

        override func resetCursorRects() {
            if enabled, pointingHand {
                addCursorRect(bounds, cursor: .pointingHand)
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(
                NSTrackingArea(
                    rect: .zero,
                    options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                    owner: self,
                    userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) {
            guard enabled, !inside else { return }
            inside = true
            onHover?(true)
        }

        override func mouseExited(with event: NSEvent) {
            guard inside else { return }
            inside = false
            onHover?(false)
        }
    }
}

// MARK: - offscreen render support

/// True while `--render-screens` is exporting PNGs. ImageRenderer skips
/// ScrollView content, so scrolling containers go static in that mode.
private struct ScreenRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var screenRendering: Bool {
        get { self[ScreenRenderingKey.self] }
        set { self[ScreenRenderingKey.self] = newValue }
    }

    /// True inside the Settings window, where a former pane is a tab.
    var settingsEmbedded: Bool {
        get { self[SettingsEmbeddedKey.self] }
        set { self[SettingsEmbeddedKey.self] = newValue }
    }
}

private struct SettingsEmbeddedKey: EnvironmentKey {
    static let defaultValue = false
}

/// A pane-level scroll container that degrades to a static stack when the
/// offscreen renderer is driving.
struct PaneScroll<Content: View>: View {
    @Environment(\.screenRendering) private var rendering
    @ViewBuilder var content: Content

    var body: some View {
        if rendering {
            VStack(spacing: 0) {
                content
                Spacer(minLength: 0)
            }
        } else {
            ScrollView {
                content
            }
        }
    }
}
