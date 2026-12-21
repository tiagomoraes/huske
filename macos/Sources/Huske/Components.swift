// Água parada components: the one vocabulary every screen is built from.
//
// Rules (DESIGN.md):
// - Content sits on the canvas. No cards around lists or documents; a grouped
//   `Form` is the only boxed surface, and it is the system's.
// - Buttons follow one authorial capsule vocabulary across every canvas,
//   sheet and popover: Primary (high-contrast ink capsule), Secondary (frosted
//   top-lit capsule), Record (signal red capsule), SubtleSignal (ruby-tinted
//   frosted capsule for Stop beside neutral transport actions), in Title Case.
//   Inside grouped Settings Forms, native system buttons keep capsule geometry.
//   Icons appear on icon-only controls (which always carry `help`) and on
//   universal hardware transport controls (Record, Pause, Stop).
// - Headings, row labels, tooltips and sentences are in sentence case.
// - One word for the engine's chunk: "piece", everywhere a person reads it.
// - Red is the recording light and nothing else. Errors use `Theme.err`.
// - Selection is a neutral wash (`Theme.selection`), never the accent.

import SwiftUI

// MARK: - text

/// The page's one title, with an optional line under it.
struct PageTitle<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.ui(24, .semibold))
                    .kerning(-0.35)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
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
    }
}

extension PageTitle where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// A group header in a list on the canvas: "Today", "On the way".
struct ListHeader: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.ui(12, .semibold))
            .foregroundStyle(Theme.ink3)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - controls

/// An icon-only control: borderless, a hover wash, and always a tooltip.
struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(active ? Theme.ink : Theme.ink2)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous)
                        .fill(active || hovering ? Theme.selection : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - rows on the canvas

/// The neutral wash behind a row on the canvas: selected, or hovered.
struct RowWash: ViewModifier {
    var selected: Bool
    var hovering: Bool

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous)
                    .fill(selected ? Theme.selection : (hovering ? Theme.selection.opacity(0.55) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous))
    }
}

extension View {
    func rowWash(selected: Bool, hovering: Bool = false) -> some View {
        modifier(RowWash(selected: selected, hovering: hovering))
    }
}

// MARK: - window state

/// Whether the window draws as the one in front. Hand-drawn washes and
/// highlights fade with it, as the system's own selection does; state (the
/// recording red) stays. `appearsActive` from the macOS 27 SDK on, AppKit's
/// control-active state before.
@propertyWrapper
struct WindowActive: DynamicProperty {
    #if compiler(>=6.4)
    @Environment(\.appearsActive) private var appearsActive
    var wrappedValue: Bool { appearsActive }
    #else
    @Environment(\.controlActiveState) private var state
    var wrappedValue: Bool { state != .inactive }
    #endif

    init() {}
}

// MARK: - clocks

/// A running clock: each second the digits that change roll over instead
/// of swapping (a plain swap with Reduce Motion).
private struct TickingDigits: ViewModifier {
    let value: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(.numericText(countsDown: false))
            .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: value)
    }
}

extension View {
    func tickingDigits(_ value: String) -> some View {
        modifier(TickingDigits(value: value))
    }
}

// MARK: - notices and empty states

/// A quiet sentence about something that needs attention, with the way to
/// fix it right there. Not a card: a tinted well, one line where it fits.
struct Notice: View {
    enum Kind { case info, warning, error }

    let kind: Kind
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .font(.ui(13))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(LinkButtonStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous)
                .fill(color.opacity(0.09))
        )
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch kind {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch kind {
        case .info: return Theme.info
        case .warning: return Theme.warn
        case .error: return Theme.err
        }
    }
}

/// Nothing here yet: a symbol, what this place is for, and what to do.
struct EmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    init(symbol: String, title: String, message: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.ink3)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .font(.ui(15, .semibold))
                .foregroundStyle(Theme.ink)
            if let message {
                Text(message)
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320)
            }
            actions
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

extension EmptyState where Actions == EmptyView {
    init(symbol: String, title: String, message: String? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

// MARK: - settings

/// A switch in a grouped Form, with the plain-words line under its title
/// that macOS draws in secondary ink.
struct FormToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
                .dimsWhenDisabled()
            if let detail {
                Text(detail)
                    .dimsWhenDisabled()
            }
        }
    }
}

/// A footnote under a group of settings: why, or what happens next.
struct FormNote: View {
    let text: String
    var color: Color = Theme.ink2

    init(_ text: String, color: Color = Theme.ink2) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.ui(11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dimsWhenDisabled()
    }
}
