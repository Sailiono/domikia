import Charts
import SwiftUI

public struct BillingCharts: View {
    public let energy: EnergySummaryState
    public let chargerRows: [MeterMonthRow]
    public let palette: ThemePalette

    public init(energy: EnergySummaryState, chargerRows: [MeterMonthRow], palette: ThemePalette) {
        self.energy = energy
        self.chargerRows = chargerRows
        self.palette = palette
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("家充占比")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.inkSecondary)
                    Text(energy.hasHomeShare ? "\(Int(energy.homeSharePct.rounded()))%" : "--")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.teal)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 2) {
                    Text("较外充已省")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.inkSecondary)
                    Text("¥\(Int(energy.estimatedSavedRmb.rounded()))")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.accent)
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .trailing, spacing: 2) {
                    Text("充电效率")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.inkSecondary)
                    Text(energy.hasEfficiency ? String(format: "%.1f%%", energy.efficiencyPct) : "--")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            GeometryReader { geo in
                let share = energy.hasHomeShare ? max(0, min(100, energy.homeSharePct)) : 50
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(palette.teal)
                        .frame(width: geo.size.width * share / 100.0)
                    Rectangle()
                        .fill(palette.amber)
                }
            }
            .frame(height: 6)
            .clipShape(Capsule())

            HStack(spacing: 8) {
                Text("家充 \(Int(energy.trackedHomeKwh.rounded())) kWh")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.teal)
                Text("·")
                    .foregroundStyle(palette.inkMuted)
                Text("外充 \(Int(energy.trackedExternalKwh.rounded())) kWh")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.amber)
                Spacer()
                Text("损耗 \(Int(energy.netLossKwh.rounded())) kWh")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.inkMuted)
            }

            if !chargerRows.isEmpty {
                Chart(chargerRows) { row in
                    BarMark(
                        x: .value("月份", String(row.month.suffix(2)) + "月"),
                        y: .value("家充", row.chargerWh / 1000.0)
                    )
                    .foregroundStyle(palette.teal.gradient)
                    .cornerRadius(4)

                    BarMark(
                        x: .value("月份", String(row.month.suffix(2)) + "月"),
                        y: .value("外充", row.externalWh / 1000.0)
                    )
                    .foregroundStyle(palette.amber.gradient)
                    .cornerRadius(4)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic) { _ in
                        AxisValueLabel()
                            .font(.system(size: 10))
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisValueLabel()
                            .font(.system(size: 10))
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .frame(height: 110)
                .padding(.top, 4)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }
}
