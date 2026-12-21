// Huske's visual language on iOS, "Água parada" (still water) — mirrors
// DESIGN.md and macos/Sources/Huske/Theme.swift. Compiled into both the app
// and the Live Activity extension, so it uses extension-safe API only.
//
// A cool porcelain canvas in light mode, deep obsidian in dark mode, ink in
// three steps, and one signal red that means "recording" and nothing else.
// Content sits on the canvas or soft wells (no bordered card stacks); Liquid
// Glass belongs to floating controls.

import SwiftUI
import UIKit

enum Brand {
    // MARK: surfaces

    /// The screen's ground.
    static let canvas = dynamic(light: 0xFCFCFD, dark: 0x111316)
    /// Soft content grouping on the canvas: player well, settings groups.
    static let well = dynamic(light: 0xF2F3F5, dark: 0x1A1D21, highLight: 0xECEEF2, highDark: 0x1F2329)
    /// Lifted surface for secondary controls and sheets (matches macOS raised).
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x24272C)
    /// Sunken track or pressed well.
    static let sunken = dynamic(light: 0xE6E8EB, dark: 0x0B0D10)
    /// Tactile scrubber groove with legible contrast on `well`.
    static let scrubberTrack = dynamic(light: 0xD2D6DE, dark: 0x343944, highLight: 0x9CA2AE, highDark: 0x575F6E)
    /// The one hairline in the system: list dividers and control edges.
    static let hairline = dynamic(light: 0xE6E8EB, dark: 0x2A2E34, highLight: 0xB8BDC6, highDark: 0x4A505A)
    /// Neutral interactive wash.
    static let selection = dynamic(light: 0x1C1E22, dark: 0xF2F3F5, alpha: 0.075, darkAlpha: 0.09)

    // MARK: ink

    /// Primary text and primary button fill.
    static let ink = dynamic(light: 0x1C1E22, dark: 0xF2F3F5, highLight: 0x0F1114, highDark: 0xFFFFFF)
    /// Secondary text: metadata, explanations, excerpts (WCAG AA on canvas & well).
    static let ink2 = dynamic(light: 0x555962, dark: 0xA6ABB4, highLight: 0x363A42, highDark: 0xC8CED6)
    /// Tertiary marks: margin timecodes, hints, chevrons, faint dividers.
    static let ink3 = dynamic(light: 0x70757F, dark: 0x838993, highLight: 0x494E58, highDark: 0xA9B0BA)

    // MARK: signal & semantic states

    /// The recording light. Red means "recording" and nothing else.
    static let signal = dynamic(light: 0xE0452B, dark: 0xFF5B40)
    static let onSignal = Color.white
    static let ok = dynamic(light: 0x2B7A52, dark: 0x5BC48F)
    static let warn = dynamic(light: 0x96600F, dark: 0xE3A64F)
    /// Crimson, distinct from signal red: an error is not a recording.
    static let err = dynamic(light: 0xC8283E, dark: 0xFF6F7D)
    /// Information is neutral, as on the Mac: not a problem, not an action.
    static let info = ink2

    /// Fixed dark-mode tokens for the Live Activity (Dynamic Island is black;
    /// the Lock Screen banner gets an obsidian tint).
    enum Live {
        static let bg = Color(uiColor: UIColor(rgb: 0x111316))
        static let well = Color(uiColor: UIColor(rgb: 0x1A1D21))
        static let ink = Color(uiColor: UIColor(rgb: 0xF2F3F5))
        static let ink2 = Color(uiColor: UIColor(rgb: 0xA6ABB4))
        static let ink3 = Color(uiColor: UIColor(rgb: 0x838993))
        static let signal = Color(uiColor: UIColor(rgb: 0xFF5B40))
        static let warn = Color(uiColor: UIColor(rgb: 0xE3A64F))
        static let ok = Color(uiColor: UIColor(rgb: 0x5BC48F))
    }

    // MARK: geometry (concentric radii)

    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 16
    static let radiusLG: CGFloat = 20
    static let radiusXL: CGFloat = 28
    /// Concentric with iPhone display bezel at 12 pt horizontal inset.
    static let radiusDeck: CGFloat = 38

    // MARK: motion (ease-out quint; 160 / 240 / 420 ms — mirrors macOS)

    static let easeFast = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.16)
    static let ease = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
    static let settle = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
    static let morph = Animation.smooth(duration: 0.42)
    /// Shutter → deck → mini transport on the iPhone: the same glass changing shape.
    static let fold = Animation.smooth(duration: 0.45)

    private static func dynamic(
        light: UInt32,
        dark: UInt32,
        highLight: UInt32? = nil,
        highDark: UInt32? = nil,
        alpha: CGFloat = 1,
        darkAlpha: CGFloat? = nil
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let isHigh = traits.accessibilityContrast == .high
            let rgb: UInt32 = if isDark {
                isHigh ? (highDark ?? dark) : dark
            } else {
                isHigh ? (highLight ?? light) : light
            }
            return UIColor(rgb: rgb)
                .withAlphaComponent(isDark ? (darkAlpha ?? alpha) : alpha)
        })
    }
}

/// The Huske mark: vertical recording spine + three receding transcript lines
/// on a 48-unit pill grid. Shared across the app and the Live Activity widget.
struct LogoMark: View {
    var lit: Bool = true
    var spineColor: Color? = nil
    var lineColor: Color = Brand.ink
    /// The live mark (mini transport): the three lines scale with the input,
    /// 0…1 each, floored so the mark never vanishes. All 1 is the mark at rest.
    var fractions: [Double] = [1, 1, 1]

    var body: some View {
        Canvas { context, size in
            let u = min(size.width, size.height) / 48.0
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                let rect = CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 2.75 * u, style: .continuous),
                    with: .color(color))
            }
            let spine = spineColor ?? (lit ? Brand.signal : Brand.ink3)
            bar(5.25, 1.5, 5.5, 44.5, spine)
            for (index, line) in [(19.5, 27.0), (30.0, 19.0), (40.5, 11.0)].enumerated() {
                let fraction = index < fractions.count ? min(max(fractions[index], 0), 1) : 1
                bar(15.75, line.0, max(5.5, line.1 * (0.3 + 0.7 * fraction)), 5.5, lineColor)
            }
        }
        .accessibilityHidden(true)
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

// MARK: - motion (Reduce Motion–aware everywhere)

extension View {
    /// An animation that honours Reduce Motion: with it on, the change still
    /// happens as a crisp crossfade instead of movement.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(BrandMotionModifier(animation: animation, value: value))
    }
}

private struct BrandMotionModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .linear(duration: 0.12) : animation, value: value)
    }
}

// MARK: - type (system faces, Dynamic Type–scaling, zero bundled fonts)

/// Apple's own faces, matching macOS `Fonts.swift`:
/// - `ui`       SF Pro: interface labels, buttons, headings.
/// - `reading`  New York: what people said (transcripts, excerpts).
/// - `figures`  SF Pro with tabular digits: clocks, timecodes, durations.
/// - `code`     SF Mono: paths and diagnostics only.
extension Font {
    static func ui(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: .default, weight: weight)
    }

    static func reading(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: .serif, weight: weight)
    }

    static func figures(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: .default, weight: weight).monospacedDigit()
    }

    static func code(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: .monospaced, weight: weight)
    }

    /// Fixed-size display numerals — pair with `@ScaledMetric` whenever the
    /// enclosing surface scales with Dynamic Type.
    static func fixedFigures(_ size: CGFloat, _ weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight, design: .default).monospacedDigit()
    }

    /// Fixed-size SF Pro — for Dynamic Island compact slots with hard bounds.
    static func fixedUI(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}
