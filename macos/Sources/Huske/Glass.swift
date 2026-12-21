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
    func glassSurface<S: Shape>(
        in shape: S, interactive: Bool = false, tint: Color? = nil
    ) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive, tint: tint))
    }

    @ViewBuilder
    fileprivate func platformGlass<S: Shape>(
        in shape: S, interactive: Bool, tint: Color?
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

    fileprivate func materialSurface<S: Shape>(in shape: S, tint: Color?) -> some View {
        background {
            ZStack {
                shape.fill(.regularMaterial)
                if let tint { shape.fill(tint.opacity(0.85)) }
                shape.strokeBorderIfPossible(Theme.hairline)
            }
        }
    }
}

/// ImageRenderer draws nothing for a glass effect (and drops what sits on
/// it), so the offscreen renderer gets a raised surface in the same shape.
private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    @Environment(\.screenRendering) private var rendering

    func body(content: Content) -> some View {
        if rendering {
            content.background {
                ZStack {
                    shape.fill(Theme.raised)
                    if let tint { shape.fill(tint.opacity(0.85)) }
                    shape.stroke(Theme.hairline, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.07), radius: 5, y: 1.5)
            }
        } else {
            content.platformGlass(in: shape, interactive: interactive, tint: tint)
        }
    }
}

/// Glass surfaces that sit close together merge and morph as one on
/// macOS 26 (`GlassEffectContainer`). Before 26 it is a plain container.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    @Environment(\.screenRendering) private var rendering

    var body: some View {
        if rendering {
            content
        } else {
            container
        }
    }

    @ViewBuilder
    private var container: some View {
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

extension View {
    /// The record control's own glass, in a toolbar item whose shared glass
    /// is hidden: Record tinted with the signal, the transport plain, every
    /// state with the same `id` inside one `GlassGroup`, so a change of state
    /// morphs one shape into the next on macOS 26. Four points of glass
    /// around a 28-point row, the height of the toolbar's own groups.
    /// Before 26 it adds nothing: there the control is a system button or
    /// brings a material capsule (`toolbarCapsuleBeforeGlass`).
    func controlGlass(tint: Color? = nil, id: String, in namespace: Namespace.ID) -> some View {
        modifier(ControlGlass(tint: tint, id: id, namespace: namespace))
    }
}

private struct ControlGlass: ViewModifier {
    let tint: Color?
    let id: String
    let namespace: Namespace.ID
    @Environment(\.screenRendering) private var rendering

    func body(content: Content) -> some View {
        if rendering {
            content.padding(4).glassSurface(in: Capsule(), tint: tint)
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content
                    .padding(4)
                    .glassEffect(GlassStyle.make(interactive: true, tint: tint), in: Capsule())
                    .glassEffectID(id, in: namespace)
            } else {
                content
            }
            #else
            content
            #endif
        }
    }
}

/// Shapes inside glass or near a window's corner: concentric with what holds
/// them, so an inner corner follows the outer one at every inset.
enum Concentric {
    /// A rounded rectangle concentric with its container (`ConcentricRectangle`
    /// on macOS 26), never tighter than `minimum`. Before 26, and where the
    /// container's shape is unknown, a rounded rectangle of `minimum`.
    static func rect(minimum radius: CGFloat) -> AnyShape {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            return AnyShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(radius)), isUniform: true))
        }
        #endif
        return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// How a scroll view meets the toolbar above it on macOS 26: `.hard` where
/// pinned headers need a clear line (a list with day sections), `.soft`
/// where text runs on (a document). One per view.
enum ScrollEdge {
    case hard, soft
}

extension View {
    /// The top scroll edge style on macOS 26; before 26 the system's bar
    /// keeps its own edge.
    @ViewBuilder
    func scrollEdge(_ edge: ScrollEdge) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(edge == .hard ? .hard : .soft, for: .top)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// A fill for a control or well that sits on glass (a popover, the
    /// palette): a translucent wash such as `Theme.selection`, never glass of
    /// its own. With Reduce Transparency it lies on an opaque base, as the
    /// glass under it does.
    func glassFill<S: Shape>(_ color: Color, in shape: S) -> some View {
        background { GlassFill(shape: shape, color: color) }
    }
}

private struct GlassFill<S: Shape>: View {
    let shape: S
    let color: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            shape.fill(color)
        }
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
