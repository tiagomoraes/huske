// Liquid Glass, only where DESIGN.md allows it: controls that float over
// content (the toolbar transport, the command palette). Never content, and
// never glass on glass. The sidebar and toolbar are glass already because
// they are the system's own, so nothing here draws them.
//
// macOS 26 gets the real material. macOS 14 and 15 get the system's regular
// material in the same shape. `#if compiler(>=6.2)` keeps this file building
// with Xcode 16 (CI's Swift 6.1), whose SDK has no glass API at all.

import SwiftUI

extension View {
    /// A floating control surface: Liquid Glass on macOS 26, the regular
    /// material with a hairline before it.
    @ViewBuilder
    func glassSurface<S: Shape>(
        in shape: S, interactive: Bool = false, tint: Color? = nil
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            glassEffect(GlassStyle.make(interactive: interactive, tint: tint), in: shape)
        } else {
            materialSurface(in: shape, tint: tint)
        }
        #else
        materialSurface(in: shape, tint: tint)
        #endif
    }

    /// The same surface as a capsule, the shape of every floating control.
    func glassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        glassSurface(in: Capsule(), interactive: interactive, tint: tint)
    }

    /// Gives a toolbar item a capsule of its own before macOS 26. From 26 on
    /// the toolbar draws the glass itself, and a second one would be glass
    /// on glass.
    @ViewBuilder
    func toolbarCapsuleBeforeGlass() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self
        } else {
            padding(.horizontal, 4).materialSurface(in: Capsule(), tint: nil)
        }
        #else
        padding(.horizontal, 4).materialSurface(in: Capsule(), tint: nil)
        #endif
    }

    private func materialSurface<S: Shape>(in shape: S, tint: Color?) -> some View {
        background {
            ZStack {
                shape.fill(.regularMaterial)
                if let tint { shape.fill(tint.opacity(0.85)) }
                shape.strokeBorderIfPossible(Theme.hairline)
            }
        }
    }
}

/// Glass surfaces that sit close together merge and morph as one on
/// macOS 26 (`GlassEffectContainer`). Before 26 it is a plain container.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private enum GlassStyle {
    static func make(interactive: Bool, tint: Color?) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
#endif

private extension Shape {
    /// A half-point edge drawn inside the shape (any shape, not only the
    /// insettable ones `strokeBorder` needs).
    func strokeBorderIfPossible(_ color: Color) -> some View {
        stroke(color, lineWidth: 0.5)
    }
}
