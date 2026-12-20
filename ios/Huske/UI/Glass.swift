// Liquid Glass for floating iOS controls (recorder dock, header status pill,
// scanner caption). Never applied to content rows or reading surfaces.
//
// iOS 26+ uses real `.glassEffect` + `GlassEffectContainer`; iOS 18–25 falls
// back to Apple's regular material with a delicate specular hairline.

import SwiftUI

extension View {
    func glassSurface<S: Shape>(
        in shape: S, interactive: Bool = false, tint: Color? = nil
    ) -> some View {
        modifier(IOSGlassSurface(shape: shape, interactive: interactive, tint: tint))
    }

    func glassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        glassSurface(in: Capsule(), interactive: interactive, tint: tint)
    }

    func glassMorphID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        modifier(IOSGlassMorphID(id: id, namespace: namespace))
    }
}

private struct IOSGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(IOSGlassStyle.make(interactive: interactive, tint: tint), in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        let isDark = colorScheme == .dark
        return content
            .background {
                ZStack {
                    shape.fill(.regularMaterial)
                    if let tint { shape.fill(tint) }
                }
            }
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.18 : 0.65),
                            isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.08),
                        ],
                        startPoint: .top,
                        endPoint: .bottom),
                    lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(isDark ? 0.35 : 0.10), radius: 18, y: 8)
    }
}

private struct IOSGlassMorphID<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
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
@available(iOS 26.0, *)
private enum IOSGlassStyle {
    static func make(interactive: Bool, tint: Color?) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
#endif
