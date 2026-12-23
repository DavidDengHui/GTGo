import SwiftUI

enum BlinkTheme {
    static let accent = Theme.adaptive(light: 0x1F85FA, dark: 0x58A6FF)
    static let accentFill = Theme.adaptive(light: 0x1F85FA, dark: 0x2E7CE8)
    static let success = Theme.adaptive(light: 0x29C270, dark: 0x45D98C)
    static let warning = Theme.adaptive(light: 0xFAA329, dark: 0xFFB84D)
    static let danger = Theme.adaptive(light: 0xF0474D, dark: 0xFF6B6B)
    static let dangerFill = Theme.adaptive(light: 0xF0474D, dark: 0xD94A4F)
}

/// Native Liquid Glass surface on iOS 26+ (system `glassEffect`); system
/// material fallback on older systems. No custom strokes or shadows.
private struct BlinkGlassPanel: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint),
                                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                content.glassEffect(.regular,
                                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

private struct BlinkGlassCapsule: ViewModifier {
    var tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint), in: Capsule())
            } else {
                content.glassEffect(.regular, in: Capsule())
            }
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

extension View {
    func blinkGlassPanel(cornerRadius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(BlinkGlassPanel(cornerRadius: cornerRadius, tint: tint))
    }

    func blinkGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(BlinkGlassCapsule(tint: tint))
    }
}

struct MapCircleButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .nativeGlassButtonStyle()
        .compatCircleButtonBorder()
        .accessibilityLabel(label)
    }
}

struct PulseDot: View {
    var color: Color

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 9))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
