// The shutter's face, the same instrument as the Mac's menu bar
// `RecordShutter`: a hairline ring around a flat, solid `signal` disc that
// closes in place into a rounded Stop square. No gloss, glow or glass: the
// red is the only thing on it. Shared by the app's shutter and the Live
// Activity's Stop, so the square is the same everywhere.

import SwiftUI

struct ShutterFace: View {
    var diameter: CGFloat
    /// True: the rounded Stop square. False: the open disc (Record).
    var closed: Bool
    var pressed: Bool = false
    var ringColor: Color
    var signal: Color = Brand.signal

    var body: some View {
        let geometry = Self.geometry(diameter: diameter, closed: closed)
        ZStack {
            Circle()
                .strokeBorder(ringColor, lineWidth: geometry.ring)
            RoundedRectangle(cornerRadius: geometry.corner, style: .continuous)
                .fill(signal)
                .frame(width: geometry.side, height: geometry.side)
                .scaleEffect(pressed ? 0.86 : 1)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
    }

    /// The macOS shutter's proportions (ring 4, gap 6, disc 56 at 76 pt); the
    /// Stop square is 54 % of the disc with corners at 28 % of its side.
    static func geometry(diameter: CGFloat, closed: Bool) -> (ring: CGFloat, side: CGFloat, corner: CGFloat) {
        let ring = (diameter * 0.052 * 4).rounded() / 4
        let gap = (diameter * 0.08 * 4).rounded() / 4
        let open = diameter - 2 * (ring + gap)
        let side = closed ? (open * 0.54).rounded() : open
        let corner = closed ? (side * 0.28).rounded() : side / 2
        return (ring, side, corner)
    }
}
