import SwiftUI

public struct ThemePalette: Sendable {
    public let isDark: Bool
    public let bg: Color
    public let stageFloor: Color
    public let surface: Color
    public let surfaceElevated: Color
    public let surfacePill: Color
    public let cardFill: Color
    public let glassInnerPillBg: Color
    public let glassRimTop: Color
    public let glassRimBottom: Color
    public let border: Color
    public let borderStrong: Color
    public let cardShadow: Color
    public let inkPrimary: Color
    public let inkSecondary: Color
    public let inkMuted: Color
    public let accent: Color
    public let accentDim: Color
    public let onAccent: Color
    public let teal: Color
    public let tealDim: Color
    public let tealGlow: Color
    public let valley: Color
    public let valleyDim: Color
    public let amber: Color
    public let amberDim: Color
    public let coral: Color
    public let coralDim: Color
    public let indigo: Color
    public let indigoDim: Color
    public let trackBg: Color
    public let scrim: Color

    public static let dark = ThemePalette(
        isDark: true,
        bg: Color(hex: 0x0C0E11),
        stageFloor: Color(hex: 0x090B0E),
        surface: Color(hex: 0x15191F),
        surfaceElevated: Color(hex: 0x1D232B),
        surfacePill: Color(hex: 0x262E38),
        cardFill: Color(hex: 0x161B22).opacity(0.92),
        glassInnerPillBg: Color.white.opacity(0.086),
        glassRimTop: Color.white.opacity(0.23),
        glassRimBottom: Color.white.opacity(0.07),
        border: Color.white.opacity(0.11),
        borderStrong: Color.white.opacity(0.20),
        cardShadow: Color.black.opacity(0.32),
        inkPrimary: Color(hex: 0xF3F5F7),
        inkSecondary: Color(hex: 0xAAB4BF),
        inkMuted: Color(hex: 0x8A95A1),
        accent: Color(hex: 0x2DD4BF),
        accentDim: Color(hex: 0x2DD4BF).opacity(0.14),
        onAccent: Color(hex: 0x06201C),
        teal: Color(hex: 0x2DD4BF),
        tealDim: Color(hex: 0x2DD4BF).opacity(0.13),
        tealGlow: Color(hex: 0x2DD4BF).opacity(0.22),
        valley: Color(hex: 0x60A5FA),
        valleyDim: Color(hex: 0x60A5FA).opacity(0.14),
        amber: Color(hex: 0xF0AE4A),
        amberDim: Color(hex: 0xF0AE4A).opacity(0.14),
        coral: Color(hex: 0xFF646B),
        coralDim: Color(hex: 0xFF646B).opacity(0.15),
        indigo: Color(hex: 0x8B7CF8),
        indigoDim: Color(hex: 0x8B7CF8).opacity(0.13),
        trackBg: Color(hex: 0x252C35),
        scrim: Color.black.opacity(0.68)
    )

    public static let light = ThemePalette(
        isDark: false,
        bg: Color(hex: 0xEFECE6),
        stageFloor: Color(hex: 0xE8E5DD),
        surface: Color(hex: 0xFAFAF7),
        surfaceElevated: Color(hex: 0xECE9E1),
        surfacePill: Color(hex: 0xE3DFD5),
        cardFill: Color(hex: 0xFAF9F5).opacity(0.96),
        glassInnerPillBg: Color(hex: 0x10161B).opacity(0.07),
        glassRimTop: Color.white.opacity(0.88),
        glassRimBottom: Color.black.opacity(0.12),
        border: Color.black.opacity(0.08),
        borderStrong: Color.black.opacity(0.14),
        cardShadow: Color(hex: 0x182026).opacity(0.07),
        inkPrimary: Color(hex: 0x171C20),
        inkSecondary: Color(hex: 0x59636E),
        inkMuted: Color(hex: 0x88929C),
        accent: Color(hex: 0x0A7E6A),
        accentDim: Color(hex: 0x0A7E6A).opacity(0.10),
        onAccent: Color.white,
        teal: Color(hex: 0x0A7E6A),
        tealDim: Color(hex: 0x0A7E6A).opacity(0.095),
        tealGlow: Color(hex: 0x0A7E6A).opacity(0.19),
        valley: Color(hex: 0x2E63F2),
        valleyDim: Color(hex: 0x2E63F2).opacity(0.095),
        amber: Color(hex: 0xC97A10),
        amberDim: Color(hex: 0xC97A10).opacity(0.11),
        coral: Color(hex: 0xD93036),
        coralDim: Color(hex: 0xD93036).opacity(0.095),
        indigo: Color(hex: 0x5E5CE6),
        indigoDim: Color(hex: 0x5E5CE6).opacity(0.095),
        trackBg: Color(hex: 0xDFDCD4),
        scrim: Color.black.opacity(0.40)
    )

    public static func resolve(_ colorScheme: ColorScheme) -> ThemePalette {
        colorScheme == .dark ? .dark : .light
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public enum DomikiaSprings {
    public static let interactive: Animation = .spring(response: 0.35, dampingFraction: 0.85)
    public static let layout: Animation = .spring(response: 0.50, dampingFraction: 0.90)
    public static let hotspot: Animation = .spring(response: 0.40, dampingFraction: 0.78)
}

public struct DomikiaCardModifier: ViewModifier {
    let palette: ThemePalette
    let radius: CGFloat
    let rimColor: Color?

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(palette.cardFill)
                    .shadow(color: palette.cardShadow, radius: 10, x: 0, y: 3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                rimColor ?? palette.glassRimTop,
                                rimColor ?? palette.border,
                                rimColor ?? palette.glassRimBottom,
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
            )
    }
}

public extension View {
    func domikiaCard(_ palette: ThemePalette, radius: CGFloat = 22, rimColor: Color? = nil) -> some View {
        modifier(DomikiaCardModifier(palette: palette, radius: radius, rimColor: rimColor))
    }

    func domikiaInnerPill(_ palette: ThemePalette, radius: CGFloat = 14) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(palette.glassInnerPillBg))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(palette.border, lineWidth: 0.5))
    }
}
