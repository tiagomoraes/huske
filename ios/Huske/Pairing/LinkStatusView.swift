// The link to the paired Mac as a glyph and plain words. Used on the Mac
// screen and inside the home header pill.

import SwiftUI

/// Filled spruce = Mac is reachable, hairline ring = away, crisp ink arc =
/// connecting now, warn ring = waiting, crimson = needs your action.
struct LinkGlyph: View {
    let state: LinkState
    var isBusy = false

    var body: some View {
        Group {
            switch state {
            case .visible:
                StatusDot(color: Brand.ok, size: 6.5, pulsing: isBusy)
            case .connected:
                StatusDot(color: Brand.ok, size: 6.5, pulsing: true)
            case .connecting:
                StateRing(kind: .progress(nil), size: 9.5)
            case .retrying:
                Circle().strokeBorder(Brand.warn, lineWidth: 1.25).frame(width: 7, height: 7)
            case .localNetworkOff, .rejected:
                Circle().fill(Brand.err).frame(width: 6.5, height: 6.5)
            case .searching, .noWiFi, .paused:
                Circle().strokeBorder(Brand.ink3, lineWidth: 1.25).frame(width: 7, height: 7)
            }
        }
        .frame(width: 10, height: 10)
        .accessibilityHidden(true)
    }
}

/// Glyph + words. The countdown ticks on its own while retrying.
struct LinkStatusLine: View {
    let state: LinkState
    var isBusy = false

    var body: some View {
        if case .retrying = state {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                line(now: context.date)
            }
        } else {
            line(now: Date())
        }
    }

    private func line(now: Date) -> some View {
        HStack(spacing: 7) {
            LinkGlyph(state: state, isBusy: isBusy)
            Text(state.label(now: now))
                .font(.figures(.footnote))
                .foregroundStyle(state.needsSettings || state.needsPairing ? Brand.err : Brand.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
