import AppKit

/// The small piece of session state encoded into the menu-bar mark.
enum HuskeMenuBarState {
    case idle
    case recording
    case paused
    case stopping

    var accessibilityLabel: String {
        switch self {
        case .idle: "Huske — not recording"
        case .recording: "Huske — recording"
        case .paused: "Huske — recording paused"
        case .stopping: "Huske — finishing recording"
        }
    }
}

extension NSImage {
    /// A compact, monochrome menu-bar signature built on the exact 48-unit
    /// Still Water pill grid (scaled 1/3 onto a 14×16 logical frame) so the
    /// menu bar matches ``LogoMark`` and the App Icon: full pill strokes with
    /// the three receding transcript lines bottom-aligned flush with the spine.
    ///
    /// The transcript lines never change — the spine is the performer:
    ///
    /// - **idle**: the plain Still Water mark.
    /// - **recording**: the spine lights a record lamp — a dot floats above a
    ///   shortened pill spine, like a live indicator on a mast.
    /// - **paused**: the spine splits into twin full-height pill bars — the
    ///   pause symbol built from the logo's own stroke.
    /// - **stopping**: the spine dissolves into three descending dots while
    ///   the last words are written out.
    ///
    /// Every state shares one 14-unit-wide silhouette, so the status item
    /// never changes width and neighbouring menu extras never shift. This is a
    /// single-colour template glyph (`isTemplate = true`), so macOS inverts and
    /// highlights it for light/dark wallpapers exactly like an SF Symbol.
    static func huskeMenuBarGlyph(
        for state: HuskeMenuBarState,
        pointSize: CGFloat = 15
    ) -> NSImage {
        let logicalHeight: CGFloat = 16
        let logicalWidth: CGFloat = 14
        let unit = pointSize / logicalHeight
        let image = NSImage(
            size: NSSize(width: logicalWidth * unit, height: pointSize), flipped: true
        ) { rect in
            let scale = rect.height / logicalHeight

            func scaledRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat)
                -> CGRect
            {
                CGRect(
                    x: rect.minX + x * scale,
                    y: rect.minY + y * scale,
                    width: width * scale,
                    height: height * scale)
            }

            /// Full capsule pill (`radius = min(width, height) / 2`), matching
            /// the 48-unit Still Water `LogoMark` pill bars.
            func pill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                let r = min(width, height) * 0.5 * scale
                NSBezierPath(
                    roundedRect: scaledRect(x, y, width, height),
                    xRadius: r,
                    yRadius: r
                ).fill()
            }

            func dot(_ x: CGFloat, _ y: CGFloat, diameter: CGFloat) {
                NSBezierPath(
                    ovalIn: scaledRect(x, y, diameter, diameter)
                ).fill()
            }

            // Three receding pill lines bottom-aligned flush with the spine
            // (bottom = 15.40), mirroring LogoMark (y = 19.5 / 30.0 / 40.5 on 48u).
            func transcriptLines(x: CGFloat = 4.5, trim: CGFloat = 0) {
                pill(x, 6.55, 8.9 - trim, 1.85)
                pill(x, 10.05, 6.3 - trim * 0.65, 1.85)
                pill(x, 13.55, 3.7 - trim * 0.35, 1.85)
            }

            NSColor.black.setFill()

            switch state {
            case .idle:
                pill(1.0, 0.6, 1.85, 14.8)
                transcriptLines()
            case .recording:
                // Record lamp lit above the shortened mast.
                dot(0.525, 0.6, diameter: 2.8)
                pill(1.0, 4.6, 1.85, 10.8)
                transcriptLines()
            case .paused:
                // The spine splits into twin full-height pause pills.
                pill(0.5, 0.6, 1.65, 14.8)
                pill(2.95, 0.6, 1.65, 14.8)
                transcriptLines(x: 6.1, trim: 1.6)
            case .stopping:
                // The spine dissolves into three dots while finishing.
                dot(0.925, 1.4, diameter: 2.0)
                dot(0.925, 7.0, diameter: 2.0)
                dot(0.925, 12.6, diameter: 2.0)
                transcriptLines()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}

extension NSImage {
    /// The menu-bar mark, optionally followed by a short text ("in 4m ·
    /// Weekly sync"). One template image, so macOS tints mark and text alike
    /// for light, dark and highlighted menu bars.
    static func huskeMenuBarLabel(for state: HuskeMenuBarState, text: String?) -> NSImage {
        let glyph = huskeMenuBarGlyph(for: state)
        guard let text, !text.isEmpty else { return glyph }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
        ]
        let measured = (text as NSString).size(withAttributes: attributes)
        let gap: CGFloat = 4
        let height = max(glyph.size.height, ceil(measured.height))
        let size = NSSize(width: glyph.size.width + gap + ceil(measured.width), height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            glyph.draw(
                in: NSRect(
                    x: 0, y: (height - glyph.size.height) / 2,
                    width: glyph.size.width, height: glyph.size.height))
            (text as NSString).draw(
                at: NSPoint(x: glyph.size.width + gap, y: (height - measured.height) / 2),
                withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }
}
