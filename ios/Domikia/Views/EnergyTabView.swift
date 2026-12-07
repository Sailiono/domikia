import SwiftUI

struct EnergyTabView: View {
    @Environment(DomikiaStore.self) private var store

    let palette: ThemePalette
    let isWideLayout: Bool
    @Binding var selectedAlias: String
    let minuteTick: Int
    let onRunCommand: (String, String, String) -> Void
    let onConfirmL3: (String, String, String, String, String) -> Void

    @State private var selectedGuestKwh: Int = 20
    @State private var guestExpanded: Bool = false
    @State private var sectionTab: Int = 0 // 0=充电与电价, 1=账单与对账

    private var charger: ChargerState { store.snapshot.charger }
    private var vehicle: VehicleState { store.snapshot.vehicle }
    private var energy: EnergySummaryState { store.snapshot.energy }

    private let chargerModes = ["谷电定时(22:00)", "踩点充满(08:00)", "插枪立即充", "仅手动"]

    private static let shanghaiCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .gmt
        return cal
    }()

    private var nowMinutesShanghai: Int {
        _ = minuteTick
        let comps = Self.shanghaiCalendar.dateComponents([.hour, .minute], from: Date())
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private var isValleyNow: Bool {
        let mins = nowMinutesShanghai
        return mins >= 22 * 60 || mins < 8 * 60
    }

    private var periodCountdown: String {
        let mins = nowMinutesShanghai
        let remMin: Int
        if mins >= 22 * 60 {
            remMin = 24 * 60 - mins + 8 * 60
        } else if mins < 8 * 60 {
            remMin = 8 * 60 - mins
        } else {
            remMin = 22 * 60 - mins
        }
        let h = remMin / 60
        let m = remMin % 60
        let suffix = isValleyNow ? "转峰" : "转谷"
        return h > 0 ? "\(h)h\(m)m\(suffix)" : "\(m)m\(suffix)"
    }

    private func shortModeLabel(_ mode: String) -> String {
        if mode.hasPrefix("谷电") { return "谷电定时" }
        if mode.hasPrefix("踩点") { return "出发充满" }
        if mode.hasPrefix("插枪") { return "插枪即充" }
        return "手动控制"
    }

    private var estimateTopUpText: String {
        let cur = vehicle.socPct
        let tgt = charger.targetSocPct > 0 ? charger.targetSocPct : vehicle.limitSocPct
        if cur >= tgt { return "已达目标" }
        let rate = isValleyNow ? 0.3353 : 0.5653
        let eff = charger.efficiencyPct > 50 ? charger.efficiencyPct / 100.0 : 0.914
        let estRmb = max(0.5, ((tgt - cur) * 0.82 / eff) * rate)
        return String(format: "补至 %d%% 约 ¥%.1f", Int(tgt.rounded()), estRmb)
    }

    private var wallboxSubtitle: String {
        String(format: "车端 %d%% · 本月 %.1f kWh", Int(vehicle.socPct.rounded()), charger.monthKwh)
    }

    private var displayRows: [MeterMonthRow] {
        let src = selectedAlias == "charger" ? store.chargerRows : store.homeRows
        return src.reversed()
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                if isWideLayout {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(spacing: 12) {
                            wallboxCard
                            tariffAndStatsCard
                            vehicleBatteryCard
                            guestRow
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: 12) {
                            kpiRow
                            BillingCharts(energy: energy, chargerRows: store.chargerRows, palette: palette)
                            reconciliationCard
                            ledgerCard
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    sectionSwitcher

                    if sectionTab == 0 {
                        wallboxCard
                        tariffAndStatsCard
                        vehicleBatteryCard
                        guestRow
                    } else {
                        kpiRow
                        BillingCharts(energy: energy, chargerRows: store.chargerRows, palette: palette)
                        reconciliationCard
                        ledgerCard
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 58)
            .padding(.bottom, 28)
        }
        .onAppear {
            let cur = Int(charger.guestLimitKwh.rounded())
            if cur > 0 { selectedGuestKwh = cur }
        }
        .onChange(of: charger.guestLimitKwh) { _, next in
            let cur = Int(next.rounded())
            if cur > 0 { selectedGuestKwh = cur }
        }
    }

    private var sectionSwitcher: some View {
        HStack(spacing: 6) {
            switcherBtn("充电与电价", selected: sectionTab == 0, activeColor: palette.accent) {
                HapticEngine.trigger(.tick)
                withAnimation(DomikiaSprings.interactive) { sectionTab = 0 }
            }
            switcherBtn("账单与对账", selected: sectionTab == 1, activeColor: palette.teal) {
                HapticEngine.trigger(.tick)
                withAnimation(DomikiaSprings.interactive) { sectionTab = 1 }
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
    }

    private func switcherBtn(_ title: String, selected: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(Capsule().fill(selected ? activeColor : Color.clear))
        }
        .buttonStyle(.plain)
    }

    private var wallboxCard: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(charger.charging ? palette.teal : (charger.plugged ? palette.amber : palette.inkMuted))
                            .frame(width: 8, height: 8)
                        Text("车辆充电")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("· \(charger.charging ? "充电中" : charger.statusDesc)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                        if charger.stale {
                            Text("离线")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.coral)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.coralDim))
                        }
                    }
                    Text(wallboxSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.inkSecondary)
                    Text("累计 \(Int(charger.totalKwh.rounded())) kWh")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    if charger.charging || (charger.hasPower && charger.powerKw > 0.05) {
                        HStack(alignment: .lastTextBaseline, spacing: 3) {
                            Text(String(format: "%.1f", charger.powerKw))
                                .font(.system(size: 34, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(charger.charging ? palette.teal : palette.inkPrimary)
                            Text("kW")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.inkSecondary)
                        }
                    } else {
                        Text(charger.plugged ? "已插枪待充" : "空闲待机")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(charger.plugged ? palette.amber : palette.inkMuted)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(charger.plugged ? palette.amberDim : palette.surfaceElevated))
                    }

                    if charger.sessionKwh > 0.05 {
                        Text(String(format: "本次 %.1f kWh", charger.sessionKwh))
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.teal)
                    }
                }
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(isValleyNow ? palette.teal : palette.amber)
                    .frame(width: 7, height: 7)
                Text("\(isValleyNow ? "谷电 ¥0.335/度" : "峰平 ¥0.565/度") · \(periodCountdown)")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                Spacer()
                Text(estimateTopUpText)
                    .font(.system(size: 11.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isValleyNow ? palette.teal : palette.inkPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .domikiaInnerPill(palette, radius: 12)

            SlideToConfirm(
                plugged: charger.plugged,
                charging: charger.charging,
                stale: charger.stale,
                busy: store.busyAction,
                palette: palette
            ) {
                onRunCommand("charger.primary", charger.charging ? "stop" : "start", "{}")
            }

            SocTargetPicker(
                currentSoc: vehicle.socPct,
                targetSoc: charger.targetSocPct,
                effectiveMaxSoc: charger.effectiveMaxSocPct,
                disabled: charger.stale,
                palette: palette
            ) { soc in
                onRunCommand("charger.primary", "set_target_soc", "{\"soc\":\(soc)}")
            }

            HStack(spacing: 6) {
                ForEach(chargerModes, id: \.self) { m in
                    let selected = charger.mode == m
                    Button {
                        HapticEngine.trigger(.tick)
                        onRunCommand("charger.primary", "set_mode", "{\"mode\":\"\(m)\"}")
                    } label: {
                        Text(shortModeLabel(m))
                            .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                            .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? palette.accent : palette.glassInnerPillBg))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .domikiaCard(palette, radius: 22)
    }

    private var tariffAndStatsCard: some View {
        VStack(spacing: 12) {
            HStack {
                Text("峰谷时段 · 分时电价")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(isValleyNow ? "当前谷电" : "当前峰电")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isValleyNow ? palette.teal : palette.amber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(isValleyNow ? palette.tealDim : palette.amberDim))
            }

            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let progress = CGFloat(nowMinutesShanghai) / 1440.0
                    let dotX = min(w - 10, max(2, w * progress - 5))

                    ZStack(alignment: .leading) {
                        HStack(spacing: 0) {
                            Rectangle().fill(palette.teal).frame(width: w * 0.333)
                            Rectangle().fill(palette.amberDim).frame(width: w * 0.583)
                            Rectangle().fill(palette.teal)
                        }
                        .frame(height: 6)
                        .clipShape(Capsule())

                        Circle()
                            .fill(Color.white)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(isValleyNow ? palette.teal : palette.amber, lineWidth: 2.2))
                            .offset(x: dotX)
                    }
                }
                .frame(height: 12)

                HStack {
                    Text("00:00")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkMuted)
                    Spacer()
                    Text("08:00 峰段")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkMuted)
                    Spacer()
                    Text("22:00 谷段")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.teal)
                }
            }

            HStack(spacing: 8) {
                statCol("本月家充", value: String(format: "%.1f kWh", charger.monthKwh), color: palette.inkPrimary, alignment: .leading)
                statCol("近6月家充", value: "\(Int(charger.totalKwh.rounded())) kWh", color: palette.inkPrimary, alignment: .center)
                statCol("较外充已省", value: "¥\(Int(energy.estimatedSavedRmb.rounded()))", color: palette.teal, alignment: .trailing)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private func statCol(_ title: String, value: String, color: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(palette.inkSecondary)
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : (alignment == .trailing ? .trailing : .center))
    }

    private var vehicleBatteryCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text("车端电池与能耗")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(vehicle.hasSoh ? String(format: "健康度 %.1f%%", vehicle.sohPct) : "实时同步")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.teal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.tealDim))
            }

            HStack(spacing: 8) {
                batteryPill("百公里电耗", value: vehicle.hasAvgConsumption ? String(format: "%.1f kWh", vehicle.avgConsumptionKwh) : "--", color: palette.inkPrimary)
                batteryPill("累计均耗", value: vehicle.totalAvgConsumptionKwh > 0 ? String(format: "%.1f kWh", vehicle.totalAvgConsumptionKwh) : "--", color: palette.inkPrimary)
                batteryPill("电池温度", value: vehicle.hasBatteryTemp ? "\(Int(vehicle.batteryTempC.rounded()))°C" : "待采集", color: palette.teal)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private func batteryPill(_ title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(palette.inkSecondary)
            Text(value)
                .font(.system(size: 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .domikiaInnerPill(palette, radius: 12)
    }

    private var guestRow: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("访客借桩")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        if charger.guestAllow {
                            Text("已放行")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.amber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.amberDim))
                        }
                    }
                    Text(
                        charger.guestAlert
                            ? "检测到异常/陌生车辆待核验"
                            : "限额 \(Int(charger.guestLimitKwh.rounded())) kWh · 硬件私钥签发"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(charger.guestAlert ? palette.coral : palette.inkSecondary)
                }
                Spacer()

                if charger.guestAllow {
                    Button("收回") {
                        onRunCommand("charger.primary", "guest_deny", "{}")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.coral)
                    .controlSize(.small)
                } else {
                    Button {
                        withAnimation(DomikiaSprings.interactive) {
                            guestExpanded.toggle()
                        }
                    } label: {
                        Text(guestExpanded ? "收起" : "授权借用")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(palette.glassInnerPillBg))
                            .overlay(Capsule().strokeBorder(palette.border, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if guestExpanded && !charger.guestAllow {
                HStack(spacing: 8) {
                    ForEach([10, 20, 40], id: \.self) { k in
                        let selected = selectedGuestKwh == k
                        Button {
                            selectedGuestKwh = k
                        } label: {
                            Text("\(k) kWh")
                                .font(.system(size: 11.5, weight: selected ? .bold : .regular))
                                .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 12).fill(selected ? palette.accent : palette.surfaceElevated))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Button("硬件签名放行") {
                        onConfirmL3(
                            "授权访客充电",
                            "当前插枪周期将放行本次充电，限额 \(selectedGuestKwh) kWh（自动锁止）。",
                            "charger.primary",
                            "guest_allow",
                            "{\"kwh\":\(selectedGuestKwh)}"
                        )
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.amber)
                    .controlSize(.small)
                    .disabled(!charger.plugged || charger.plugCycleId.isEmpty)
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20, rimColor: charger.guestAlert ? palette.coral : nil)
    }

    private var kpiRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("车库 · \(!store.chargerRows.isEmpty && store.chargerRows.count < 12 ? "近\(store.chargerRows.count)月" : "年")")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkSecondary)
                Text(String(format: "¥%.2f", energy.chargerMeterYearCost))
                    .font(.system(size: 20, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.teal)
                Text("\(Int(energy.chargerMeterYearKwh.rounded())) kWh")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .domikiaCard(palette, radius: 18)

            VStack(alignment: .leading, spacing: 4) {
                Text("住宅 · \(!store.homeRows.isEmpty && store.homeRows.count < 12 ? "近\(store.homeRows.count)月" : "年")")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkSecondary)
                Text(String(format: "¥%.2f", energy.homeMeterYearCostRmb))
                    .font(.system(size: 20, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent)
                Text("\(Int(energy.homeMeterYearKwh.rounded())) kWh")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .domikiaCard(palette, radius: 18)
        }
    }

    private var reconciliationCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text("表桩对账核验")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if energy.hasEfficiency {
                    Text(String(format: "充电效率 %.1f%%", energy.efficiencyPct))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.teal)
                }
            }

            HStack(spacing: 8) {
                batteryPill("电网表计已结", value: "\(Int(energy.settledMeterKwh.rounded())) kWh", color: palette.inkPrimary)
                batteryPill("家充桩统计", value: "\(Int(energy.settledChargerKwh.rounded())) kWh", color: palette.teal)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private var ledgerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("月度账单")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()

                ledgerTabBtn("车库", selected: selectedAlias == "charger", color: palette.teal) {
                    selectedAlias = "charger"
                }
                ledgerTabBtn("住宅", selected: selectedAlias == "home", color: palette.accent) {
                    selectedAlias = "home"
                }
            }

            if !energy.lastedDate.isEmpty {
                Text("更新 \(energy.lastedDate)")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkMuted)
            }

            ForEach(displayRows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(row.month)
                                .font(.system(size: 13, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(palette.inkPrimary)
                            if row.adjusted {
                                Text("跨月")
                                    .font(.system(size: 10))
                                    .foregroundStyle(palette.amber)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(palette.amberDim))
                            }
                        }
                        if selectedAlias == "charger" {
                            Text("桩 \(Int((row.chargerWh / 1000).rounded())) kWh · 外 \(Int((row.externalWh / 1000).rounded())) kWh")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(palette.inkMuted)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "¥%.2f", row.costCents / 100.0))
                            .font(.system(size: 14, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(selectedAlias == "charger" ? palette.teal : palette.accent)
                        Text("\(selectedAlias == "charger" ? "表 " : "")\(String(format: "%.1f kWh", row.meterWh / 1000.0))")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(.vertical, 7)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(palette.border).frame(height: 0.5)
                }
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private func ledgerTabBtn(_ title: String, selected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .bold : .regular))
                .foregroundStyle(selected ? palette.onAccent : palette.inkSecondary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(selected ? color : palette.glassInnerPillBg))
        }
        .buttonStyle(.plain)
    }
}
