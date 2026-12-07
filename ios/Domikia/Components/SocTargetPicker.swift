import SwiftUI

public struct SocTargetPicker: View {
    public let currentSoc: Double
    public let targetSoc: Double
    public let effectiveMaxSoc: Double
    public let disabled: Bool
    public let palette: ThemePalette
    public let onSelectSoc: (Int) -> Void

    public init(
        currentSoc: Double,
        targetSoc: Double,
        effectiveMaxSoc: Double,
        disabled: Bool,
        palette: ThemePalette,
        onSelectSoc: @escaping (Int) -> Void
    ) {
        self.currentSoc = currentSoc
        self.targetSoc = targetSoc
        self.effectiveMaxSoc = effectiveMaxSoc
        self.disabled = disabled
        self.palette = palette
        self.onSelectSoc = onSelectSoc
    }

    private var roundedTarget: Int { Int(targetSoc.rounded()) }
    private var roundedMax: Int { Int(effectiveMaxSoc.rounded()) }

    private var presets: [Int] {
        var out = [70, 80, 85, 90, 95, 100].filter { $0 <= roundedMax }
        if !out.contains(roundedMax) && (50 ... 100).contains(roundedMax) {
            out.append(roundedMax)
        }
        while out.count > 5 {
            out.removeFirst()
        }
        return out
    }

    private func clampTarget(_ val: Int) -> Int {
        min(roundedMax, max(50, val))
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                HStack(spacing: 8) {
                    Text("目标 \(roundedTarget)%")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.teal)

                    if roundedTarget < roundedMax {
                        Text("上限 \(roundedMax)%")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.amber)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(palette.amberDim))
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        HapticEngine.trigger(.tick)
                        onSelectSoc(clampTarget(roundedTarget - 1))
                    } label: {
                        Text("−1%")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Capsule().fill(palette.glassInnerPillBg))
                            .overlay(Capsule().strokeBorder(palette.border, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .opacity(disabled || roundedTarget <= 50 ? 0.45 : 1.0)
                    .disabled(disabled || roundedTarget <= 50)

                    Button {
                        HapticEngine.trigger(.tick)
                        onSelectSoc(clampTarget(roundedTarget + 1))
                    } label: {
                        Text("+1%")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Capsule().fill(palette.glassInnerPillBg))
                            .overlay(Capsule().strokeBorder(palette.border, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .opacity(disabled || roundedTarget >= roundedMax ? 0.45 : 1.0)
                    .disabled(disabled || roundedTarget >= roundedMax)
                }
            }

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let curPct = min(100, max(0, currentSoc)) / 100.0
                let plannedPct = max(0, min(effectiveMaxSoc, targetSoc) - min(100, currentSoc)) / 100.0
                let blockedPct = max(0, 100 - effectiveMaxSoc) / 100.0

                HStack(spacing: 0) {
                    Rectangle()
                        .fill(palette.accent)
                        .frame(width: w * curPct)
                    Rectangle()
                        .fill(palette.teal)
                        .frame(width: w * plannedPct)
                    Spacer(minLength: 0)
                    if blockedPct > 0 {
                        Rectangle()
                            .fill(palette.borderStrong)
                            .frame(width: w * blockedPct)
                    }
                }
                .animation(DomikiaSprings.interactive, value: roundedTarget)
            }
            .frame(height: 8)
            .background(Capsule().fill(palette.trackBg))
            .clipShape(Capsule())

            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    let selected = roundedTarget == preset
                    Button {
                        HapticEngine.trigger(.tick)
                        onSelectSoc(preset)
                    } label: {
                        Text("\(preset)%")
                            .font(.system(size: 12, weight: selected ? .bold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(selected ? palette.onAccent : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                Capsule().fill(selected ? palette.accent : palette.surfaceElevated)
                            )
                            .overlay(
                                Capsule().strokeBorder(selected ? palette.accent : palette.border, lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)
                }
            }
        }
    }
}
