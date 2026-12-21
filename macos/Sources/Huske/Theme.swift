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

    /// The content's ground: the stage, the document, the lists. Never the
    /// window's: the title bar, toolbar and sidebar are the system's.
    static let canvas = dynamic(light: 0xFCFCFD, dark: 0x111316)
    /// A soft group on the canvas: cards, setting groups, the dictionary.
    static let well = dynamic(light: 0xF2F3F5, dark: 0x1A1D21, highLight: 0xECEEF2, highDark: 0x1F2329)
    /// Something lifted off a well: a chip, a stand-in control.
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x24272C)
    /// Where people type: fields and consoles, one step off the well.
    static let field = dynamic(light: 0xFFFFFF, dark: 0x111316)
    /// The only line in the system: row separators and field edges.
    static let hairline = dynamic(light: 0xE6E8EB, dark: 0x2A2E34, highLight: 0xB8BDC6, highDark: 0x4A505A)
    /// A selected row or a hovered one, by opacity: a neutral wash of ink.
    static let selection = dynamic(
        light: 0x1C1E22, dark: 0xF2F3F5, alpha: 0.075, darkAlpha: 0.085, highAlpha: 0.14, highDarkAlpha: 0.16)
    /// The sidebar's selected row: the same neutral wash, a touch firmer so
    /// it holds on the sidebar's glass.
    static let sidebarSelection = dynamic(
        light: 0x1C1E22, dark: 0xF2F3F5, alpha: 0.085, darkAlpha: 0.11, highAlpha: 0.16, highDarkAlpha: 0.2)

    // MARK: ink

    /// Text that matters.
    static let ink = dynamic(light: 0x1C1E22, dark: 0xF2F3F5, highLight: 0x0F1114, highDark: 0xFFFFFF)
    /// Secondary text: explanations, meta, labels beside values (6:1).
    static let ink2 = dynamic(light: 0x5C6068, dark: 0xA3A8B0, highLight: 0x363A42, highDark: 0xC8CED6)
    /// Tertiary marks: timecodes in a margin, hints, disabled (3:1, never
    /// the only place something essential is said).
    static let ink3 = dynamic(light: 0x8E929A, dark: 0x6E737B, highLight: 0x494E58, highDark: 0xA9B0BA)

    // MARK: signal and accent

    /// The recording light. Red means "recording" and nothing else.
    static let signal = dynamic(light: 0xE0452B, dark: 0xFF5B40)
    static let onSignal = Color.white
    /// Selection, focus, switches, links. The app declares a muted brick red
    /// (`Assets.xcassets/AccentColor`, light #B4472F, dark #D4644D): darker
    /// and quieter than `signal`, so a switch never reads as recording. A
    /// person who picked their own macOS accent colour sees theirs instead.
    static let accent = Color.accentColor
    static let onAccent = Color.white

    // MARK: states (each one reads at 4.5:1 or better on the canvas)

    static let ok = dynamic(light: 0x2B7A52, dark: 0x5BC48F, highLight: 0x1F5F3F, highDark: 0x7DD9A9)
    static let warn = dynamic(light: 0x96600F, dark: 0xE3A64F, highLight: 0x774A08, highDark: 0xF0BC6E)
    /// Crimson, a different red from the signal: an error is not a recording.
    static let err = dynamic(light: 0xC8283E, dark: 0xFF6F7D, highLight: 0xA81F33, highDark: 0xFF919B)
    /// Information is neutral: it isn't a problem and it isn't something to
    /// act on, so it takes neither a state colour nor the accent.
    static let info = ink2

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

    /// A colour for light and dark, and for each with Increase Contrast on
    /// (the `high…` values; without them the colour keeps its usual value).
    private static func dynamic(
        light: UInt32, dark: UInt32,
        highLight: UInt32? = nil, highDark: UInt32? = nil,
        alpha: CGFloat = 1, darkAlpha: CGFloat? = nil,
        highAlpha: CGFloat? = nil, highDarkAlpha: CGFloat? = nil
    ) -> Color {
        Color(
            nsColor: NSColor(
                name: nil,
                dynamicProvider: { appearance in
                    let match = appearance.bestMatch(from: [
                        .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
                    ])
                    let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
                    let isHigh = match == .accessibilityHighContrastAqua
                        || match == .accessibilityHighContrastDarkAqua
                    let baseAlpha = isDark ? (darkAlpha ?? alpha) : alpha
                    let rgb: UInt32
                    let a: CGFloat
                    if isHigh {
                        rgb = isDark ? (highDark ?? dark) : (highLight ?? light)
                        a = isDark ? (highDarkAlpha ?? baseAlpha) : (highAlpha ?? baseAlpha)
                    } else {
                        rgb = isDark ? dark : light
                        a = baseAlpha
                    }
                    return NSColor(rgb: rgb).withAlphaComponent(a)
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

/// `withAnimation` that honours Reduce Motion, for state changed in an
/// action rather than bound to a view: with it on, a short crossfade.
@MainActor
@discardableResult
func withMotion<Result>(_ animation: Animation, _ body: () throws -> Result) rethrows -> Result {
    let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    return try withAnimation(reduce ? .linear(duration: 0.12) : animation, body)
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

// MARK: - buttons (one authorial capsule vocabulary everywhere)

/// The one main action a view is for: a crisp high-contrast ink capsule
/// (obsidian in light, porcelain in dark) with a top-lit specular edge.
struct PrimaryButtonStyle: ButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(configuration: configuration, kind: .primary, size: size)
    }
}

/// Every supporting action a view offers: a frosted, top-lit capsule that sits
/// cleanly on both canvas and Liquid Glass surfaces without muddy grey bezels.
struct SecondaryButtonStyle: ButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(configuration: configuration, kind: .secondary, size: size)
    }
}

/// Start and confirm-stop: a solid capsule lit with the signal red.
/// Reserved for recording, the one meaning red has.
struct StopButtonStyle: ButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(configuration: configuration, kind: .record, size: size)
    }
}

/// A restrained recording-red action beside neutral controls (such as Stop next
/// to Pause in the menu bar popover): tinted frosted glass instead of red text
/// on flat grey.
struct SubtleSignalButtonStyle: ButtonStyle {
    var size: ControlSizeVariant = .regular

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(configuration: configuration, kind: .subtleSignal, size: size)
    }
}

private struct CapsuleButtonBody: View {
    enum Kind { case primary, secondary, record, subtleSignal }

    let configuration: ButtonStyleConfiguration
    let kind: Kind
    let size: ControlSizeVariant

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var isDark: Bool { colorScheme == .dark }
    private var pressed: Bool { configuration.isPressed }

    var body: some View {
        configuration.label
            .font(.ui(size.fontSize, .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, size.hPad)
            .frame(height: size.height)
            .background { background }
            .overlay { border }
            .contentShape(Capsule())
            .scaleEffect(!reduceMotion && pressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.42)
            .pointingCursor(hovering: $hovering)
            .motion(Theme.easeFast, value: hovering)
            .motion(Theme.easeFast, value: pressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary:
            return Theme.canvas
        case .secondary:
            return Theme.ink
        case .record:
            return Theme.onSignal
        case .subtleSignal:
            return isDark ? Color(nsColor: NSColor(rgb: 0xFF725B)) : Theme.signal
        }
    }

    @ViewBuilder
    private var background: some View {
        switch kind {
        case .primary:
            Capsule()
                .fill(Theme.ink)
                .overlay(
                    Capsule()
                        .fill(
                            pressed
                                ? (isDark ? Color.black.opacity(0.16) : Color.white.opacity(0.16))
                                : (hovering
                                    ? (isDark ? Color.black.opacity(0.08) : Color.white.opacity(0.10))
                                    : Color.clear))
                )
                .shadow(
                    color: Color.black.opacity(isDark ? 0.24 : 0.14),
                    radius: pressed ? 1 : 4,
                    y: pressed ? 0.5 : 1.5)
        case .secondary:
            Capsule()
                .fill(secondaryFill)
                .shadow(
                    color: Color.black.opacity(isDark ? 0 : (hovering ? 0.07 : 0.045)),
                    radius: pressed ? 0.5 : 2.5,
                    y: pressed ? 0 : 1)
        case .record:
            Capsule()
                .fill(Theme.signal)
                .overlay(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(isDark ? 0.14 : 0.18), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom))
                )
                .overlay(
                    Capsule()
                        .fill(
                            pressed
                                ? Color.black.opacity(0.14)
                                : (hovering ? Color.white.opacity(0.08) : Color.clear))
                )
                .shadow(
                    color: Theme.signal.opacity(isDark ? 0.22 : 0.26),
                    radius: pressed ? 1.5 : 6,
                    y: pressed ? 0.5 : 2)
        case .subtleSignal:
            Capsule()
                .fill(
                    Theme.signal.opacity(
                        pressed
                            ? (isDark ? 0.28 : 0.22)
                            : (hovering ? (isDark ? 0.21 : 0.16) : (isDark ? 0.14 : 0.10)))
                )
        }
    }

    private var secondaryFill: Color {
        if isDark {
            if pressed { return Color.white.opacity(0.16) }
            if hovering { return Color.white.opacity(0.125) }
            return Color.white.opacity(0.075)
        } else {
            if pressed { return Color(nsColor: NSColor(rgb: 0xECEEF2)) }
            if hovering { return Color(nsColor: NSColor(rgb: 0xF5F6F8)) }
            return Theme.raised
        }
    }

    @ViewBuilder
    private var border: some View {
        switch kind {
        case .primary:
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.35 : 0.18),
                            Color.white.opacity(0.02),
                        ],
                        startPoint: .top,
                        endPoint: .bottom),
                    lineWidth: 0.5)
        case .secondary:
            if isDark {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(hovering ? 0.24 : 0.17),
                                Color.white.opacity(0.05),
                            ],
                            startPoint: .top,
                            endPoint: .bottom),
                        lineWidth: 0.5)
            } else {
                Capsule()
                    .strokeBorder(
                        Color.black.opacity(hovering ? 0.14 : 0.10),
                        lineWidth: 0.5)
            }
        case .record:
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom),
                    lineWidth: 0.5)
        case .subtleSignal:
            Capsule()
                .strokeBorder(
                    Theme.signal.opacity(hovering ? (isDark ? 0.42 : 0.34) : (isDark ? 0.28 : 0.22)),
                    lineWidth: 0.5)
        }
    }
}

/// A runtime choice between two button styles (SwiftUI's `buttonStyle`
/// takes one concrete type, and a ternary needs both branches to agree).
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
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
                .motion(Theme.easeFast, value: hovering)
        }
    }
}

/// The system's link button (`.link`) with the pointing hand of a link:
/// SwiftUI draws the link but leaves the arrow. For links among the system's
/// own controls (Settings, the model sheet), where Huske's `LinkButtonStyle`
/// would read as a different control. Disabled, the arrow stays.
struct PointingLinkButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(.link)
            .pointingCursor()
    }
}

extension PrimitiveButtonStyle where Self == PointingLinkButtonStyle {
    static var pointingLink: PointingLinkButtonStyle { PointingLinkButtonStyle() }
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

enum ControlSizeVariant {
    case regular, large, small

    var height: CGFloat {
        switch self {
        case .small: return 26
        case .regular: return 30
        case .large: return 34
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .small: return 12
        case .regular: return 13
        case .large: return 13
        }
    }

    var hPad: CGFloat {
        switch self {
        case .small: return 12
        case .regular: return 15
        case .large: return 16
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
    /// Pointing-hand cursor over clickable controls Huske draws itself
    /// (capsules, icon buttons, rows, chips, sidebar rows, popover rows,
    /// links). Pass a binding to also receive hover — tracked by AppKit, so it
    /// stays correct while scrolling and is never blocked by overlays (unlike
    /// `.onHover`). Controls macOS draws (switches, pop-up menus, segmented
    /// controls, push buttons, toolbar items, fields) keep the system's arrow.
    ///
    /// Disabled means the arrow and no hover, read from `isEnabled` where this
    /// is applied: put `.disabled` outside it (or inside a button style's
    /// body), never between the control and this modifier.
    func pointingCursor(hovering: Binding<Bool>? = nil) -> some View {
        modifier(PointerHoverModifier(hovering: hovering, pointingHand: true))
    }

    /// Hover tracking with the arrow cursor kept: for hover that is not a
    /// click target (a reveal on a row that does nothing itself).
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
