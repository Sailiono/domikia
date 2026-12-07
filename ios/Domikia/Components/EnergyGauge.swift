import SwiftUI

public struct EnergyGauge: View {
    public let socPct: Double
    public let limitSocPct: Double
    public let charging: Bool
    public let chargePowerKw: Double
    public let plugged: Bool
    public let remainChargeMin: Double
    public let palette: ThemePalette

    public init(
        socPct: Double,
        limitSocPct: Double,
        charging: Bool,
        chargePowerKw: Double,
        plugged: Bool,
        remainChargeMin: Double,
        palette: ThemePalette
    ) {
        self.socPct = socPct
        self.limitSocPct = limitSocPct
        self.charging = charging
        self.chargePowerKw = chargePowerKw
        self.plugged = plugged
        self.remainChargeMin = remainChargeMin
        self.palette = palette
    }

    private var clampedSoc: Int {
        min(100, max(0, Int(socPct.rounded())))
    }

    private var clampedLimit: Int {
        (50 ... 100).contains(Int(limitSocPct.rounded())) ? Int(limitSocPct.rounded()) : 90
    }

    private var statusCaption: String {
        if charging {
            let kw = chargePowerKw > 0.05 ? String(format: "%.1f kW", chargePowerKw) : "充电中"
            let rem = remainChargeMin > 0 ? " · 约 \(Int(remainChargeMin.rounded()))m" : ""
            return "\(kw)\(rem)"
        }
        return plugged ? "已插枪待充" : "未插枪待命"
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text("\(clampedSoc)%")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(charging ? palette.teal : palette.inkPrimary)

                    Text("上限 \(clampedLimit)%")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.glassInnerPillBg))
                }

                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    if charging {
                        Circle()
                            .fill(palette.teal)
                            .frame(width: 6, height: 6)
                    }
                    Text(statusCaption)
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(charging ? palette.teal : palette.inkSecondary)
                }
            }

            GeometryReader { geo in
                let totalW = max(1, geo.size.width)
                let fillW = max(10, totalW * CGFloat(clampedSoc) / 100.0)
                let limitX = max(0, min(totalW - 2, totalW * CGFloat(clampedLimit) / 100.0))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(palette.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.09))
                        .overlay(
                            Capsule().strokeBorder(
                                palette.isDark ? Color.white.opacity(0.15) : Color.black.opacity(0.08),
                                lineWidth: 0.5
                            )
                        )

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: palette.isDark
                                    ? [Color(hex: 0x10B981), Color(hex: 0x2DD4BF)]
                                    : [Color(hex: 0x0A7E6A), Color(hex: 0x0D9488)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: min(totalW - 2, fillW), height: 12)
                        .padding(.horizontal, 1)
                        .animation(DomikiaSprings.layout, value: clampedSoc)

                    if clampedLimit < 100 {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(palette.isDark ? Color.white.opacity(0.82) : Color(hex: 0x171C20).opacity(0.5))
                            .frame(width: 2, height: 12)
                            .offset(x: limitX)
                            .animation(DomikiaSprings.interactive, value: clampedLimit)
                    }
                }
            }
            .frame(height: 14)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .domikiaCard(palette, radius: 18)
    }
}
