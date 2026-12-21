// Liquid Glass for the iPhone app, and the only file that names iOS 26 API.
//
// Glass belongs to controls that float over content and to nothing else
// (docs/design/liquid-glass-proposal.md § 2.3). The closed list:
//   - the recording deck and its mini transport,
//   - the player bar on a transcript,
//   - the round search and Mac buttons on the library's bottom bar,
//   - the caption over the QR scanner's video.
// The system draws its own bars, sheets and menus; nothing here imitates them.
//
// Every iOS 26 call sits behind `#if compiler(>=6.2)` (CI also builds with
// Xcode 16.4 / Swift 6.1, whose SDK has none of it) and `#available`, with a
// plain material fallback for iOS 18–25: `.regularMaterial` and one hairline.
// No gradient rim, no shadow, no imitation of the specular edge.

import SwiftUI

enum LiquidGlass {
    /// True where the system draws Liquid Glass.
    static var isAvailable: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }
}

// MARK: - glass surfaces (the closed list only)

extension View {
    /// Draws this control's own glass. `tint` is for the scanner caption over
    /// video only; nothing on the canvas is tinted.
    func glassSurface<S: Shape>(
        in shape: S, interactive: Bool = false, tint: Color? = nil
    ) -> some View {
        modifier(IOSGlassSurface(shape: shape, interactive: interactive, tint: tint))
    }

    func glassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        glassSurface(in: Capsule(), interactive: interactive, tint: tint)
    }

    /// Lets two glass shapes in one `GlassGroup` morph into each other.
    func glassMorphID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        modifier(IOSGlassMorphID(id: id, namespace: namespace))
    }

    /// Glass that appears or goes away materializes in place (the deck
    /// around the shutter) instead of fading as a flat layer.
    func glassMaterializes() -> some View {
        modifier(IOSGlassMaterialize())
    }

    /// A round floating button on glass: search and Mac on the bottom bar.
    func floatingGlassButton() -> some View {
        modifier(FloatingGlassButton())
    }
}

private struct IOSGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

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

    /// The material already turns opaque with Reduce Transparency; the tint
    /// (scanner caption) is the only thing drawn by hand.
    private func fallback(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.regularMaterial)
                    if let tint { shape.fill(reduceTransparency ? tint.opacity(1) : tint) }
                }
            }
            .overlay { shape.stroke(Brand.hairline, lineWidth: 0.5) }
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

private struct IOSGlassMaterialize: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffectTransition(.materialize)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct FloatingGlassButton: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 48

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .buttonStyle(MaterialCircleButtonStyle(diameter: min(diameter, 60)))
    }
}

/// iOS 18–25: the same round button on the regular material.
private struct MaterialCircleButtonStyle: ButtonStyle {
    let diameter: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(.body, .medium))
            .foregroundStyle(Brand.ink)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(.regularMaterial))
            .overlay(Circle().stroke(Brand.hairline, lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Circle())
    }
}

/// Glass shapes inside share one light and morph into each other.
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

// MARK: - shapes

enum GlassShape {
    /// A floating panel by the bottom of the screen (deck, mini transport,
    /// player): concentric with the display's corners on iOS 26, never
    /// tighter than `minimum`; a fixed continuous radius before that.
    static func floating(minimum: CGFloat, fallback: CGFloat) -> AnyShape {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return AnyShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(minimum)), isUniform: true))
        }
        #endif
        return AnyShape(RoundedRectangle(cornerRadius: fallback, style: .continuous))
    }
}

// MARK: - system chrome (bars, subtitle, search)

extension View {
    /// A bar the content scrolls under. iOS 26: `safeAreaBar`, so the scroll
    /// edge is the system's. Before: a plain inset; floating panels bring
    /// their own material, and a docked row draws the system `.bar` itself.
    func bottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(BottomBar(bar: bar()))
    }

    /// iOS 26's subtitle under the navigation title; nothing before (the
    /// caller shows the same words in its content instead).
    func navigationSubtitleIfAvailable(_ subtitle: Text) -> some View {
        modifier(NavigationSubtitle(subtitle: subtitle))
    }

    /// iOS 26: search collapses into a round glass button until it is used.
    func minimizedSearch() -> some View {
        modifier(MinimizedSearch())
    }
}

private struct BottomBar<Bar: View>: ViewModifier {
    let bar: Bar

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: .bottom, spacing: 0) { bar }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            bar.frame(maxWidth: .infinity)
        }
    }
}

private struct NavigationSubtitle: ViewModifier {
    let subtitle: Text

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.navigationSubtitle(subtitle)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct MinimizedSearch: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.searchToolbarBehavior(.minimize)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - the library's bottom toolbar (iOS 26)

extension View {
    /// iOS 26: the system bottom toolbar carries the library's controls —
    /// search minimized into a round glass button at the leading end, the
    /// shutter in the middle on no glass of its own (it is hardware), and
    /// `trailing` as a round glass button. `showsShutter` false leaves the
    /// middle empty (the mini transport sits above); `isHidden` hides the
    /// whole bar (the open recording deck covers it). Nothing before iOS 26:
    /// the caller lays out its own bar.
    func libraryToolbar<Center: View, Trailing: View>(
        showsShutter: Bool,
        isHidden: Bool,
        @ViewBuilder center: @escaping () -> Center,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        modifier(LibraryToolbar(showsShutter: showsShutter, isHidden: isHidden, center: center, trailing: trailing))
    }
}

private struct LibraryToolbar<Center: View, Trailing: View>: ViewModifier {
    let showsShutter: Bool
    let isHidden: Bool
    let center: () -> Center
    let trailing: () -> Trailing

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .toolbar {
                    DefaultToolbarItem(kind: .search, placement: .bottomBar)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    if showsShutter {
                        ToolbarItem(placement: .bottomBar) { center() }
                            .sharedBackgroundVisibility(.hidden)
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                    }
                    ToolbarItem(placement: .bottomBar) { trailing() }
                }
                .toolbarVisibility(isHidden ? .hidden : .automatic, for: .bottomBar)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - sheet close button

extension View {
    /// The sheet's way out. iOS 26: the system close button (an X on glass).
    /// Before: a "Done" text button.
    func sheetCloseButton(_ action: @escaping () -> Void) -> some View {
        modifier(SheetCloseButton(action: action))
    }
}

private struct SheetCloseButton: ViewModifier {
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close, action: action)
                }
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: action)
            }
        }
    }
}

// MARK: - scroll edge

extension View {
    /// iOS 26: the soft scroll edge under the bottom bars, asked for
    /// explicitly so it holds while the recorder's bar replaces the toolbar.
    func softBottomScrollEdge() -> some View {
        modifier(SoftBottomScrollEdge())
    }
}

private struct SoftBottomScrollEdge: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
