import SwiftUI

/// Liquid Glass with a solid fallback when Reduce Transparency is on.
struct NibGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background {
                    shape.fill(tint.map { AnyShapeStyle($0.opacity(0.25)) }
                               ?? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)))
                }
                .overlay {
                    if contrast == .increased {
                        shape.stroke(Color.primary.opacity(0.6), lineWidth: 1)
                    }
                }
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    /// Glass background in the given shape, falling back to a solid fill with Reduce Transparency.
    func nibGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(NibGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }

    func nibGlass(cornerRadius: CGFloat = Radius.card, tint: Color? = nil, interactive: Bool = false) -> some View {
        nibGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                 tint: tint, interactive: interactive)
    }
}

/// A glass card. Content inside sits directly on the glass; don't nest glass inside.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = Spacing.m
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nibGlass(cornerRadius: Radius.card)
    }
}
