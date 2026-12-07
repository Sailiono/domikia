import SwiftUI

private struct HomeControlOrb: View {
    let label: String
    let systemImage: String
    let active: Bool
    let pending: Bool
    let activeColor: Color
    let palette: ThemePalette
    let onTap: () -> Void

    var body: some View {
        Button {
            HapticEngine.trigger(.confirm)
            onTap()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if pending {
                        Circle()
                            .strokeBorder(activeColor.opacity(0.75), lineWidth: 1.5)
                            .frame(width: 56, height: 56)
                    }

                    Group {
                        if pending {
                            ProgressView()
                                .controlSize(.small)
                                .tint(activeColor)
                        } else {
                            Image(systemName: systemImage)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(active ? Color.white : palette.inkPrimary)
                        }
                    }
                    .frame(width: 50, height: 50)
                    .background(
                        Circle().fill(
                            active
                                ? activeColor
                                : (pending ? (palette.isDark ? Color(hex: 0x161B22).opacity(0.35) : Color.white.opacity(0.55)) : Color.clear)
                        )
                    )
                    .glassEffect(
                        active
                            ? .regular.tint(activeColor).interactive()
                            : .regular.interactive(),
                        in: .circle
                    )
                    .scaleEffect(pending ? 0.94 : 1.0)
                    .animation(DomikiaSprings.interactive, value: pending)
                }
                .frame(width: 56, height: 56)

                Text(pending ? "同步中" : label)
                    .font(.system(size: 11, weight: (active || pending) ? .bold : .medium))
                    .foregroundStyle((pending || active) ? activeColor : palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}

struct HomeTabView: View {
    @Environment(DomikiaStore.self) private var store

    let palette: ThemePalette
    let isWideLayout: Bool
    let climateOpenTick: Int
    let isTabActive: Bool
    let onJumpTab: (Int) -> Void
    let onRunCommand: (String, String, String) -> Void
    let onConfirmL3: (String, String, String, String, String) -> Void

    @State private var expandedPanel: String = "" // "" | "climate" | "comfort" | "status"
    @State private var topDownActive: Bool = false
    @State private var selectedTargetTemp: Double = 24.0
    @State private var syncedTargetTemp: Double = -1
    @State private var previewSunshadePct: Double = -1
    @State private var fridgeCoolTempC: Int = 4
    @State private var fridgeWarmTempC: Int = 45
    @State private var readonlyTipText: String = ""
    @State private var readonlyTipTask: Task<Void, Never>?

    private var vehicle: VehicleState { store.snapshot.vehicle }
    private var charger: ChargerState { store.snapshot.charger }

    private var effectiveSunshadePct: Double {
        previewSunshadePct >= 0 ? previewSunshadePct : vehicle.sunshadePosPct
    }

    private func primaryRangeKm(_ v: VehicleState) -> Int {
        if v.personalizedRangeKm > 0 { return safeRoundedInt(v.personalizedRangeKm) }
        if v.comprehensiveRangeKm > 0 { return safeRoundedInt(v.comprehensiveRangeKm) }
        return safeRoundedInt(v.cltcRangeKm)
    }

    private func heroTempText(_ v: VehicleState) -> String {
        var parts: [String] = []
        if v.hasCabinTemp { parts.append(String(format: "车内 %.1f°C", v.cabinTempC)) }
        if v.hasOutsideTemp { parts.append(String(format: "车外 %.1f°C", v.outsideTempC)) }
        return parts.joined(separator: " · ")
    }

    private func singleLineStatus(_ v: VehicleState) -> String {
        var parts: [String] = []
        if v.charging {
            parts.append(v.chargePowerKw > 0.05 ? String(format: "充电中 %.1f kW", v.chargePowerKw) : "正在充电")
        } else if v.moving {
            parts.append(v.speedKmh > 0.5 ? "行驶中 \(safeRoundedInt(v.speedKmh)) km/h" : "行驶中")
        } else if v.hasLocked {
            parts.append(v.locked ? "已锁车" : "未锁车")
        } else {
            parts.append(v.online ? "在线待命" : "休眠待命")
        }
        if v.home { parts.append("停泊家中") }
        if !store.demoMode && v.stale {
            parts.append("缓存")
        } else if (v.source == "provider" || v.source == "direct") && !store.demoMode {
            parts.append("外部插件直连")
        }
        if v.hasPm25 && v.insidePm25 >= 0 {
            parts.append("PM2.5 \(safeRoundedInt(v.insidePm25))")
        }
        return parts.joined(separator: " · ")
    }

    private func unifiedChargeSubtitle() -> String {
        let tgt = safeRoundedInt(charger.targetSocPct > 0 ? charger.targetSocPct : vehicle.limitSocPct, fallback: 90)
        if vehicle.charging || charger.charging {
            let kw = charger.powerKw > 0.05 ? charger.powerKw : vehicle.chargePowerKw
            let tail = "\(safeRoundedInt(vehicle.socPct))% → \(tgt)%"
            return kw > 0.05 ? String(format: "正在充电 %.1f kW · %@", kw, tail) : "正在充电 · \(tail)"
        }
        return "\(charger.statusDesc) · 目标 \(tgt)% · \(charger.mode)"
    }

    private func modeLabel(_ mode: String) -> String {
        switch mode {
        case "auto": return "自动"
        case "daily": return "日常"
        case "computer", "pc": return "电脑"
        case "gaming", "game": return "游戏"
        case "cinema", "movie": return "观影"
        case "music": return "音乐"
        case "night": return "夜灯"
        default: return mode
        }
    }

    private func jsonStr(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    private func adjustTemp(_ delta: Double) {
        if vehicle.hasTargetTemp && syncedTargetTemp < 0 {
            selectedTargetTemp = vehicle.targetTempC
            syncedTargetTemp = selectedTargetTemp
        }
        let next = max(16, min(31, ((selectedTargetTemp + delta) * 2).rounded() / 2))
        selectedTargetTemp = next
        HapticEngine.trigger(.tick)
        if vehicle.acActive {
            onRunCommand("vehicle.primary", "ac_on", jsonStr(["tempC": next]))
        }
    }

    private func triggerBoolToggle(_ actionId: String, currentVal: Bool) {
        if !store.demoMode && (vehicle.stale || !vehicle.hvacKnown) {
            onRunCommand("vehicle.primary", "refresh", "{}")
            return
        }
        onRunCommand("vehicle.primary", actionId, jsonStr(["enabled": !currentVal]))
    }

    private func triggerComfortOrLock(_ actionId: String, params: [String: Any]) {
        guard store.demoMode else {
            HapticEngine.trigger(.tick)
            readonlyTipTask?.cancel()
            withAnimation(DomikiaSprings.interactive) {
                readonlyTipText = "已同步实时遥测，当前控制为只读状态"
            }
            readonlyTipTask = Task {
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                withAnimation(DomikiaSprings.interactive) {
                    readonlyTipText = ""
                }
            }
            return
        }
        HapticEngine.trigger(.confirm)
        onRunCommand("vehicle.primary", actionId, jsonStr(params))
    }

    private var fridgeModeNormalized: String {
        vehicle.fridgeMode == "cool" ? "cool" : "warm"
    }

    private var fridgeMinTempC: Int { fridgeModeNormalized == "cool" ? 3 : 35 }
    private var fridgeMaxTempC: Int { fridgeModeNormalized == "cool" ? 15 : 50 }

    private var currentFridgeTargetC: Int {
        let fallback = fridgeModeNormalized == "cool" ? fridgeCoolTempC : fridgeWarmTempC
        let raw = vehicle.hasFridgeTargetTemp ? safeRoundedInt(vehicle.fridgeTargetTempC, fallback: fallback) : fallback
        if (fridgeMinTempC ... fridgeMaxTempC).contains(raw) { return raw }
        return fallback
    }

    private func applyFridge(active: Bool, mode: String, tempC: Int) {
        let minT = mode == "cool" ? 3 : 35
        let maxT = mode == "cool" ? 15 : 50
        let clamped = max(minT, min(maxT, tempC))
        if mode == "cool" { fridgeCoolTempC = clamped } else { fridgeWarmTempC = clamped }
        guard active else {
            triggerComfortOrLock("fridge_set", params: ["active": false])
            return
        }
        triggerComfortOrLock("fridge_set", params: ["active": true, "mode": mode, "targetTempC": clamped])
    }

    private func openDoorSummary(_ v: VehicleState) -> String {
        var openParts: [String] = []
        if v.doorsFlOpen { openParts.append("左前门") }
        if v.doorsFrOpen { openParts.append("右前门") }
        if v.doorsRlOpen { openParts.append("左后门") }
        if v.doorsRrOpen { openParts.append("右后门") }
        if v.trunkOpen { openParts.append("后备箱") }
        if openParts.isEmpty {
            return v.hasLocked ? (v.locked ? "全车已关好锁止" : "全门已关 · 未锁车") : "四门及尾门已关"
        }
        return "未关闭：\(openParts.joined(separator: "、"))"
    }

    private func openWindowSummary(_ v: VehicleState) -> String {
        var wins: [String] = []
        if v.windowsFlOpen { wins.append("左前窗") }
        if v.windowsFrOpen { wins.append("右前窗") }
        if v.windowsRlOpen { wins.append("左后窗") }
        if v.windowsRrOpen { wins.append("右后窗") }
        return wins.isEmpty ? "四窗已全关" : "未关闭：\(wins.joined(separator: "、"))"
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                if isWideLayout {
                    HStack(alignment: .top, spacing: 18) {
                        leftPrimaryShowcase(padded: false)
                            .frame(maxWidth: .infinity)

                        VStack(spacing: 12) {
                            climatePanel
                            comfortSeatsCard
                            sunshadeAndFridgeCard
                            vehicleStatusSheet
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 16)
                } else {
                    leftPrimaryShowcase(padded: true)
                }
            }
            .padding(.top, 58)
            .padding(.bottom, 28)
        }
        .onAppear {
            if vehicle.hasTargetTemp {
                selectedTargetTemp = vehicle.targetTempC
                syncedTargetTemp = selectedTargetTemp
            }
        }
        .onChange(of: vehicle.targetTempC) { _, val in
            if val >= 16 && val <= 31 {
                withAnimation(DomikiaSprings.interactive) {
                    selectedTargetTemp = val
                }
            }
        }
        .onChange(of: climateOpenTick) { _, tick in
            if tick > 0 {
                withAnimation(DomikiaSprings.interactive) {
                    expandedPanel = "climate"
                }
            }
        }
    }

    private func leftPrimaryShowcase(padded: Bool) -> some View {
        VStack(spacing: 10) {
            heroHeader
                .padding(.horizontal, padded ? 16 : 0)

            Vehicle3DOrbitStage(
                vehicle: vehicle,
                charger: charger,
                palette: palette,
                demoMode: store.demoMode,
                isWideLayout: isWideLayout,
                sunshadePosPct: effectiveSunshadePct,
                stageHeight: isWideLayout ? 196 : 246,
                sentryActive: vehicle.sentryActive,
                pendingActionKey: store.pendingActionKey,
                isTabActive: isTabActive,
                modelFileUrl: store.demoMode ? nil : store.activeModelFileUrl,
                cameraConfig: store.demoMode ? nil : store.activeModelCamera,
                partMappings: store.demoMode ? [:] : store.activeModelParts,
                onToggleTopDown: { topDownActive = $0 },
                onTapClimate: {
                    withAnimation(DomikiaSprings.layout) { expandedPanel = "climate" }
                },
                onTapCharge: { onJumpTab(1) },
                onTapStatus: {
                    withAnimation(DomikiaSprings.layout) { expandedPanel = "status" }
                }
            )

            Text(singleLineStatus(vehicle))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, padded ? 16 : 0)

            VStack(spacing: 10) {
                carControlRow

                if !readonlyTipText.isEmpty {
                    Text(readonlyTipText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.amber)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(.regular.tint(palette.amber.opacity(0.12)), in: .capsule)
                        .transition(.opacity)
                }

                if !isWideLayout {
                    if expandedPanel == "climate" {
                        climatePanel
                    } else if expandedPanel == "comfort" {
                        comfortSeatsCard
                        sunshadeAndFridgeCard
                    } else if expandedPanel == "status" {
                        vehicleStatusSheet
                    }
                }

                quickSummaryCards
            }
            .padding(.horizontal, padded ? 16 : 0)
        }
    }

    private var heroHeader: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text("\(primaryRangeKm(vehicle))")
                            .font(.system(size: isWideLayout ? 48 : 44, weight: .bold))
                            .monospacedDigit()
                            .tracking(-1.4)
                            .foregroundStyle(palette.inkPrimary)

                        Text("km")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.inkSecondary)
                    }

                    if vehicle.cltcRangeKm > 0 && abs(vehicle.cltcRangeKm - Double(primaryRangeKm(vehicle))) >= 2 {
                        Text("CLTC 剩余 \(Int(vehicle.cltcRangeKm.rounded())) km")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 3) {
                    if vehicle.hasCabinTemp || vehicle.hasOutsideTemp {
                        Text(heroTempText(vehicle))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(vehicle.acActive ? palette.accent : palette.inkPrimary)
                    }
                    Text(
                        vehicle.hasLocked
                            ? (vehicle.locked ? "已落锁安防" : "未锁车")
                            : (vehicle.online ? "车云在线" : "低功耗待命")
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(vehicle.locked ? palette.teal : palette.inkSecondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .domikiaInnerPill(palette, radius: 14)
            }

            EnergyGauge(
                socPct: vehicle.socPct,
                limitSocPct: charger.effectiveMaxSocPct > 0 ? charger.effectiveMaxSocPct : vehicle.limitSocPct,
                charging: vehicle.charging || charger.charging,
                chargePowerKw: charger.powerKw > 0.05 ? charger.powerKw : vehicle.chargePowerKw,
                plugged: charger.plugged || vehicle.acPlugged || vehicle.dcPlugged,
                remainChargeMin: vehicle.remainChargeMin,
                palette: palette
            )
        }
    }

    private var carControlRow: some View {
        let pending = store.pendingActionKey
        return GlassEffectContainer(spacing: 10) {
            HStack(spacing: 8) {
                HomeControlOrb(
                    label: "空调",
                    systemImage: "thermometer.medium",
                    active: expandedPanel == "climate" || vehicle.acActive,
                    pending: pending == "vehicle.primary:ac_on"
                        || pending == "vehicle.primary:ac_off"
                        || pending == "vehicle.primary:ac_rapid_cool"
                        || pending == "vehicle.primary:ac_rapid_heat"
                        || pending == "vehicle.primary:defrost_set",
                    activeColor: vehicle.rapidHeat ? palette.amber : palette.accent,
                    palette: palette
                ) {
                    withAnimation(DomikiaSprings.layout) {
                        expandedPanel = expandedPanel == "climate" ? "" : "climate"
                    }
                }

                HomeControlOrb(
                    label: "舒适",
                    systemImage: "carseat.left.fill",
                    active: expandedPanel == "comfort"
                        || vehicle.seatHeatDriver > 0
                        || vehicle.seatVentDriver > 0
                        || vehicle.steeringHeat,
                    pending: false,
                    activeColor: palette.teal,
                    palette: palette
                ) {
                    withAnimation(DomikiaSprings.layout) {
                        expandedPanel = expandedPanel == "comfort" ? "" : "comfort"
                    }
                }

                HomeControlOrb(
                    label: vehicle.prepareActive ? "取消备车" : "备车",
                    systemImage: "car.fill",
                    active: vehicle.prepareActive,
                    pending: pending == "vehicle.primary:prepare_on" || pending == "vehicle.primary:prepare_off",
                    activeColor: palette.teal,
                    palette: palette
                ) {
                    onRunCommand("vehicle.primary", vehicle.prepareActive ? "prepare_off" : "prepare_on", "{}")
                }

                HomeControlOrb(
                    label: vehicle.sentryActive ? "守护中" : "哨兵",
                    systemImage: "lock.shield.fill",
                    active: vehicle.sentryActive,
                    pending: pending == "vehicle.primary:sentry_on" || pending == "vehicle.primary:sentry_off",
                    activeColor: palette.amber,
                    palette: palette
                ) {
                    if vehicle.sentryActive {
                        onConfirmL3(
                            "关闭哨兵守护",
                            "关闭后车辆将停止驻车安防监控，需通过 Face ID 硬件密钥确认。",
                            "vehicle.primary",
                            "sentry_off",
                            "{}"
                        )
                    } else {
                        onRunCommand("vehicle.primary", "sentry_on", "{}")
                    }
                }
            }
        }
    }

    private var climatePanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("座舱温控")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(
                        vehicle.hasCabinTemp
                            ? String(format: "车内 %.1f°C", vehicle.cabinTempC)
                                + (vehicle.hasOutsideTemp ? String(format: " · 车外 %.1f°C", vehicle.outsideTempC) : "")
                            : "外部插件直连控温"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(palette.inkSecondary)
                }

                Spacer()

                Button(vehicle.acActive ? "关闭空调" : "开启空调") {
                    HapticEngine.trigger(.confirm)
                    if !store.demoMode && (vehicle.stale || !vehicle.hvacKnown) {
                        onRunCommand("vehicle.primary", "refresh", "{}")
                        return
                    }
                    if vehicle.acActive {
                        onRunCommand("vehicle.primary", "ac_off", "{}")
                    } else {
                        onRunCommand("vehicle.primary", "ac_on", jsonStr(["tempC": selectedTargetTemp]))
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(vehicle.acActive ? palette.coral : palette.accent)
                .controlSize(.small)
            }

            HStack(spacing: 12) {
                Button {
                    adjustTemp(-0.5)
                } label: {
                    Text("−")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 34)
                }
                .buttonStyle(.glass)

                VStack(spacing: 1) {
                    Text(String(format: "%.1f°C", selectedTargetTemp))
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkPrimary)
                        .contentTransition(.numericText(value: selectedTargetTemp))
                    Text("设定温度")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)

                Button {
                    adjustTemp(0.5)
                } label: {
                    Text("+")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 34)
                }
                .buttonStyle(.glass)
            }
            .padding(6)
            .domikiaInnerPill(palette, radius: 16)

            HStack(spacing: 8) {
                quickClimateBtn("极速制冷", active: vehicle.rapidCool, activeColor: palette.accent) {
                    triggerBoolToggle("ac_rapid_cool", currentVal: vehicle.rapidCool)
                }
                quickClimateBtn("极速制热", active: vehicle.rapidHeat, activeColor: palette.coral) {
                    triggerBoolToggle("ac_rapid_heat", currentVal: vehicle.rapidHeat)
                }
                quickClimateBtn(vehicle.defrostActive ? "关闭除霜" : "前窗除霜", active: vehicle.defrostActive, activeColor: palette.amber) {
                    triggerBoolToggle("defrost_set", currentVal: vehicle.defrostActive)
                }
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func quickClimateBtn(_ title: String, active: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(active ? Color.white : palette.inkPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 12).fill(active ? activeColor : palette.glassInnerPillBg))
        }
        .buttonStyle(.plain)
    }

    private func levelChips(currentLevel: Int, isHeat: Bool, onSelect: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(0 ... 3, id: \.self) { lvl in
                let selected = currentLevel == lvl
                Button {
                    onSelect(lvl)
                } label: {
                    Text(lvl == 0 ? "关" : "\(lvl)")
                        .font(.system(size: 11, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 8).fill(
                                selected
                                    ? (lvl == 0 ? palette.inkMuted : (isHeat ? palette.coral : palette.teal))
                                    : palette.glassInnerPillBg
                            )
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var comfortSeatsCard: some View {
        VStack(spacing: 12) {
            HStack {
                Text("座椅与方向盘")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if !store.demoMode {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10))
                        Text("只读遥测 · 待开放")
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(palette.inkMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.glassInnerPillBg))
                } else {
                    Text("演示实时交互")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.tealDim))
                }
            }

            HStack(spacing: 10) {
                seatBlock("主驾座椅", vent: vehicle.seatVentDriver, heat: vehicle.seatHeatDriver, seatKey: "fl")
                seatBlock("副驾座椅", vent: vehicle.seatVentPassenger, heat: vehicle.seatHeatPassenger, seatKey: "fr")
            }

            HStack(spacing: 10) {
                Text("方向盘加热")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 76, alignment: .leading)
                levelChips(currentLevel: vehicle.steeringHeatLevel, isHeat: true) { lvl in
                    triggerComfortOrLock("steering_heat", params: ["level": lvl])
                }
            }
            .opacity(store.demoMode ? 1.0 : 0.72)
        }
        .padding(16)
        .domikiaCard(palette, radius: 22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func seatBlock(_ title: String, vent: Int, heat: Int, seatKey: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            Text("通风")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.inkSecondary)
            levelChips(currentLevel: vent, isHeat: false) { lvl in
                triggerComfortOrLock("seat_vent", params: ["seat": seatKey, "level": lvl])
            }
            Text("加热")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.inkSecondary)
            levelChips(currentLevel: heat, isHeat: true) { lvl in
                triggerComfortOrLock("seat_heat", params: ["seat": seatKey, "level": lvl])
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .domikiaInnerPill(palette, radius: 14)
        .opacity(store.demoMode ? 1.0 : 0.72)
    }

    private var sunshadeAndFridgeCard: some View {
        VStack(spacing: 12) {
            HStack {
                Text("遮阳帘与冷暖箱")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("天幕帘 \(Int(effectiveSunshadePct.rounded()))%")
                    .font(.system(size: 11.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(effectiveSunshadePct > 0 ? palette.teal : palette.inkSecondary)
            }

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text("全闭")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.inkMuted)
                    Slider(
                        value: Binding(
                            get: { effectiveSunshadePct },
                            set: { previewSunshadePct = ($0 / 5.0).rounded() * 5.0 }
                        ),
                        in: 0 ... 100,
                        step: 5
                    ) { editing in
                        if !editing && previewSunshadePct >= 0 {
                            let pct = Int(previewSunshadePct.rounded())
                            previewSunshadePct = -1
                            triggerComfortOrLock("sunshade_set", params: ["posPct": pct])
                        }
                    }
                    .tint(palette.teal)
                    Text("全开")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.inkMuted)
                }

                HStack(spacing: 6) {
                    ForEach([0, 35, 70, 100], id: \.self) { pct in
                        let selected = Int(effectiveSunshadePct.rounded()) == pct
                        Button {
                            triggerComfortOrLock("sunshade_set", params: ["posPct": pct])
                        } label: {
                            Text(pct == 0 ? "关闭" : "\(pct)%")
                                .font(.system(size: 11))
                                .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(RoundedRectangle(cornerRadius: 8).fill(selected ? palette.teal : palette.glassInnerPillBg))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .opacity(store.demoMode ? 1.0 : 0.72)

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("车载冷暖箱")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(
                            vehicle.fridgeActive
                                ? "\(fridgeModeNormalized == "warm" ? "制热保温" : "极速制冷") · 设定 \(currentFridgeTargetC)°C"
                                : (vehicle.hasFridgeTargetTemp
                                    ? "已关闭 · 预设 \(Int(vehicle.fridgeTargetTempC.rounded()))°C"
                                    : "已关闭 · 支持 3~15°C / 35~50°C")
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(
                            vehicle.fridgeActive
                                ? (fridgeModeNormalized == "warm" ? palette.amber : palette.accent)
                                : palette.inkSecondary
                        )
                        .lineLimit(1)
                    }
                    Spacer()

                    HStack(spacing: 5) {
                        fridgeModeBtn("制冷", active: vehicle.fridgeActive && fridgeModeNormalized == "cool", color: palette.accent) {
                            applyFridge(active: true, mode: "cool", tempC: fridgeCoolTempC)
                        }
                        fridgeModeBtn("制热", active: vehicle.fridgeActive && fridgeModeNormalized == "warm", color: palette.amber) {
                            applyFridge(active: true, mode: "warm", tempC: fridgeWarmTempC)
                        }
                        fridgeModeBtn("关", active: !vehicle.fridgeActive, color: palette.inkMuted) {
                            applyFridge(active: false, mode: fridgeModeNormalized, tempC: currentFridgeTargetC)
                        }
                    }
                }

                if vehicle.fridgeActive {
                    HStack(spacing: 10) {
                        Button {
                            applyFridge(active: true, mode: fridgeModeNormalized, tempC: currentFridgeTargetC - 1)
                        } label: {
                            Text("−")
                                .font(.system(size: 18, weight: .bold))
                                .frame(width: 40, height: 32)
                        }
                        .buttonStyle(.glass)
                        .disabled(currentFridgeTargetC <= fridgeMinTempC)

                        VStack(spacing: 1) {
                            Text("\(currentFridgeTargetC)°C")
                                .font(.system(size: 20, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(palette.inkPrimary)
                            Text(fridgeModeNormalized == "cool" ? "制冷区间 3~15°C" : "制热区间 35~50°C")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .frame(maxWidth: .infinity)

                        Button {
                            applyFridge(active: true, mode: fridgeModeNormalized, tempC: currentFridgeTargetC + 1)
                        } label: {
                            Text("+")
                                .font(.system(size: 18, weight: .bold))
                                .frame(width: 40, height: 32)
                        }
                        .buttonStyle(.glass)
                        .disabled(currentFridgeTargetC >= fridgeMaxTempC)
                    }

                    HStack(spacing: 6) {
                        let presets = fridgeModeNormalized == "cool" ? [4, 8, 12] : [40, 45, 50]
                        ForEach(presets, id: \.self) { presetC in
                            let selected = currentFridgeTargetC == presetC
                            let title = fridgeModeNormalized == "cool"
                                ? (presetC == 4 ? "4°C 冰饮" : (presetC == 8 ? "8°C 冷藏" : "12°C 果蔬"))
                                : (presetC == 40 ? "40°C 温奶" : (presetC == 45 ? "45°C 热饮" : "50°C 保温"))
                            Button {
                                applyFridge(active: true, mode: fridgeModeNormalized, tempC: presetC)
                            } label: {
                                Text(title)
                                    .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                    .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 27)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9).fill(
                                            selected
                                                ? (fridgeModeNormalized == "warm" ? palette.amber : palette.accent)
                                                : palette.cardFill
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    Text("选择「制冷 (3~15°C)」或「制热 (35~50°C)」即可精细设定箱内温度")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(11)
            .domikiaInnerPill(palette, radius: 14)
            .opacity(store.demoMode ? 1.0 : 0.78)
        }
        .padding(16)
        .domikiaCard(palette, radius: 22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func fridgeModeBtn(_ title: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .bold : .regular))
                .foregroundStyle(active ? Color.white : palette.inkSecondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 10).fill(active ? color : palette.cardFill))
        }
        .buttonStyle(.plain)
    }

    private var vehicleStatusSheet: some View {
        VStack(spacing: 10) {
            HStack {
                Text("实时车况遥测")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("只读监测 · L4 已禁用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.inkMuted)
            }

            VStack(spacing: 8) {
                telemetryRow("车门锁止", value: openDoorSummary(vehicle), color: vehicle.trunkOpen ? palette.amber : palette.inkPrimary)
                telemetryRow(
                    "车窗与天幕帘",
                    value: openWindowSummary(vehicle) + (vehicle.hasSunshade ? " · 遮阳帘 \(Int(vehicle.sunshadePosPct.rounded()))%" : ""),
                    color: palette.inkPrimary
                )
                telemetryRow(
                    "空气质量",
                    value: "PM2.5 \(vehicle.hasPm25 ? "\(Int(vehicle.insidePm25.rounded()))" : "--")"
                        + (vehicle.hasHumidity ? " · 湿度 \(Int(vehicle.insideHumidity.rounded()))%" : "")
                        + (vehicle.hasCo2 ? " · CO₂ \(Int(vehicle.insideCo2.rounded()))" : ""),
                    color: palette.inkPrimary
                )
                if vehicle.odometerKm > 0 {
                    telemetryRow("累计总里程", value: String(format: "%.1f km", vehicle.odometerKm), color: palette.inkPrimary)
                }
            }
            .padding(12)
            .domikiaInnerPill(palette, radius: 14)

            HStack(spacing: 8) {
                tireChip("左前", bar: vehicle.tires.fl, tempC: vehicle.tireTempsC.fl)
                tireChip("右前", bar: vehicle.tires.fr, tempC: vehicle.tireTempsC.fr)
                tireChip("左后", bar: vehicle.tires.rl, tempC: vehicle.tireTempsC.rl)
                tireChip("右后", bar: vehicle.tires.rr, tempC: vehicle.tireTempsC.rr)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func telemetryRow(_ label: String, value: String, color: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.inkSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    private func tireChip(_ label: String, bar: Double, tempC: Double) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(palette.inkMuted)
            Text(bar > 0 ? String(format: "%.1f", bar) : "--")
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(bar > 0 && bar < 2.2 ? palette.coral : palette.inkPrimary)
            Text(tempC > -40 ? "\(Int(tempC.rounded()))°C" : "bar")
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(palette.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .domikiaInnerPill(palette, radius: 12)
    }

    private var quickSummaryCards: some View {
        VStack(spacing: 10) {
            Button {
                HapticEngine.trigger(.tick)
                onJumpTab(1)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 16))
                        .foregroundStyle((vehicle.charging || charger.charging) ? palette.teal : palette.accent)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill((vehicle.charging || charger.charging) ? palette.tealDim : palette.accentDim))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("车辆充电")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(unifiedChargeSubtitle())
                            .font(.system(size: 12))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer()

                    if (charger.hasPower && charger.powerKw > 0.05) || vehicle.chargePowerKw > 0.05 {
                        let kw = charger.powerKw > 0.05 ? charger.powerKw : vehicle.chargePowerKw
                        Text(String(format: "%.1f kW", kw))
                            .font(.system(size: 14.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(palette.teal)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .domikiaCard(palette, radius: 20)
            }
            .buttonStyle(.plain)

            Button {
                HapticEngine.trigger(.tick)
                onJumpTab(3)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(store.snapshot.entertainment.pcOnline ? palette.accent : palette.inkSecondary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(store.snapshot.entertainment.pcOnline ? palette.accentDim : palette.glassInnerPillBg))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("居家空间")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("灯光 \(modeLabel(store.snapshot.entertainment.activeMode)) · 电脑 \(store.snapshot.entertainment.pcOnline ? "在线" : "休眠")")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .domikiaCard(palette, radius: 20)
            }
            .buttonStyle(.plain)
        }
    }
}
