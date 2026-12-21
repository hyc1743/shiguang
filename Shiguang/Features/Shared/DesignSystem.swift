import SwiftUI

extension Color {
    /// Creates a SwiftUI color from a 24-bit RGB hex integer (e.g. `0x0B0B0F`).
    init(hex: UInt, opacity: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

enum DesignTokens {
    static let canvasBackground = Color(hex: 0x0B0B0F)
    static let surface = Color(hex: 0x15151B)
    static let surfaceElevated = Color(hex: 0x1E1E27)
    static let glassFill = Color.white.opacity(0.11)
    static let glassBorder = Color.white.opacity(0.16)
    static let accentIndigo = Color(hex: 0x5B6EF5)
    static let accentBlue = Color(hex: 0x5A8DEE)
    static let destructiveRed = Color(hex: 0xF2555A)
    static let favoriteRed = Color(hex: 0xFF3B4E)
    static let freedLime = Color(hex: 0xA6E246)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.68)
    static let textTertiary = Color.white.opacity(0.45)

    // Subtle dark obsidian backing underneath material blur so foreground text
    // stays legible even over bright photographs.
    static let glassTint = Color(hex: 0x121218).opacity(0.42)
    static let cardBorder = Color.white.opacity(0.08)
    static let subtleDivider = Color.white.opacity(0.08)
}

private struct GlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Capsule()
                        .fill(.ultraThinMaterial)
                    Capsule()
                        .fill(DesignTokens.glassTint)
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(DesignTokens.glassBorder, lineWidth: 0.75)
            }
            .contentShape(Capsule())
    }
}

private struct GlassCircleModifier: ViewModifier {
    let size: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(width: size, height: size)
            .background {
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                    Circle()
                        .fill(DesignTokens.glassTint)
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(DesignTokens.glassBorder, lineWidth: 0.75)
            }
            .contentShape(Circle())
    }
}

private struct ShiguangCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let fill: Color
    let borderColor: Color

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.8)
            )
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsuleModifier())
    }

    func glassCircle(size: CGFloat = 44) -> some View {
        modifier(GlassCircleModifier(size: size))
    }

    func shiguangCard(
        cornerRadius: CGFloat = 20,
        fill: Color = DesignTokens.surface,
        borderColor: Color = DesignTokens.cardBorder
    ) -> some View {
        modifier(ShiguangCardModifier(cornerRadius: cornerRadius, fill: fill, borderColor: borderColor))
    }
}
