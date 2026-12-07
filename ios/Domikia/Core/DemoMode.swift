import Foundation

public func buildDemoSnapshot() -> SnapshotData {
    var snap = SnapshotData()
    snap.epoch = "demo_v5"
    snap.generatedAt = Int(Date().timeIntervalSince1970)
    snap.upstreamConnected = true

    var v = VehicleState()
    v.name = "我的座驾"
    v.source = "provider"
    v.online = true
    v.home = true
    v.hasHome = true
    v.socPct = 82
    v.hasSoc = true
    v.limitSocPct = 90
    v.hasLimitSoc = true
    v.chargingState = "idle"
    v.charging = false
    v.cltcRangeKm = 540
    v.comprehensiveRangeKm = 445
    v.hasComprehensiveRange = true
    v.personalizedRangeKm = 445
    v.hasPersonalizedRange = true
    v.fullRangeMonthKm = 634
    v.cautiousRangeKm = 410
    v.learningStatus = "已校准"
    v.odometerKm = 12680
    v.cabinTempC = 14.5
    v.hasCabinTemp = true
    v.targetTempC = 24.0
    v.hasTargetTemp = true
    v.outsideTempC = 5.5
    v.hasOutsideTemp = true
    v.insidePm25 = 12
    v.hasPm25 = true
    v.tiresBar.fl = 2.6
    v.tiresBar.fr = 2.6
    v.tiresBar.rl = 2.6
    v.tiresBar.rr = 2.6
    v.tires = v.tiresBar
    v.tireTempsC.fl = 9
    v.tireTempsC.fr = 9
    v.tireTempsC.rl = 8
    v.tireTempsC.rr = 9
    v.locked = true
    v.hasLocked = true
    v.hvacKnown = true
    v.steeringHeat = false
    v.steeringHeatLevel = 0
    v.sunshadeOpen = true
    v.hasSunshade = true
    v.sunshadePosPct = 35
    v.seatHeatDriver = 1
    v.seatHeatPassenger = 0
    v.seatVentDriver = 0
    v.seatVentPassenger = 0
    v.fridgeActive = true
    v.fridgeMode = "warm"
    v.fridgeTempC = 45
    v.hasFridgeTemp = true
    v.fridgeTargetTempC = 45
    v.hasFridgeTargetTemp = true
    v.avgConsumptionKwh = 15.8
    v.hasAvgConsumption = true
    v.totalAvgConsumptionKwh = 15.6
    v.batteryTempC = 26
    v.hasBatteryTemp = true
    v.sohPct = 98.4
    v.hasSoh = true
    v.insideHumidity = 44
    v.hasHumidity = true
    v.insideCo2 = 520
    v.hasCo2 = true
    v.fragranceActive = true
    v.hasFragrance = true
    v.stale = false
    snap.vehicle = v

    var c = ChargerState()
    c.statusCode = 2
    c.statusDesc = "预约待充"
    c.plugged = true
    c.charging = false
    c.vehicleTag = "self"
    c.vehicleLabel = "我的座驾 · 已插枪"
    c.mode = "谷电定时(22:00)"
    c.targetSocPct = 90
    c.effectiveMaxSocPct = 90
    c.powerW = 0
    c.powerKw = 0
    c.hasPower = true
    c.voltageV = 228
    c.currentA = 0
    c.sessionWh = 0
    c.sessionKwh = 0
    c.efficiencyPct = 91.4
    c.monthKwh = 72.0
    c.totalKwh = 1554
    c.guestAllow = false
    c.guestAlert = false
    c.guestLimitKwh = 20
    c.tokenDays = 180
    c.plugCycleId = "demo-cycle-01"
    c.stale = false
    snap.charger = c

    var e = EnergySummaryState()
    e.homeMeterYearKwh = 2920
    e.homeMeterYearCostRmb = 1696.00
    e.chargerMeterYearKwh = 1700
    e.chargerMeterYearCost = 614.00
    e.chargerMeterMonthKwh = 79.0
    e.lastedDate = "2026-12-06"
    e.settledMeterKwh = 1700
    e.settledChargerKwh = 1554
    e.netLossKwh = 146.0
    e.efficiencyPct = 91.4
    e.hasEfficiency = true
    e.trackedHomeKwh = 1554
    e.trackedExternalKwh = 232
    e.homeSharePct = 87
    e.hasHomeShare = true
    e.estimatedSavedRmb = 2280
    e.stale = false
    snap.energy = e

    var ent = EntertainmentState()
    ent.pcOnline = true
    ent.pcStage = "运行中"
    ent.lightOn = true
    ent.lightingStatus = "日常 80%"
    ent.activeMode = "daily"
    ent.brightnessPct = 80
    ent.colorTempK = 4500
    ent.tvState = "off"
    ent.tvSource = "Media Box"
    ent.tvVolume = 18
    ent.atvState = "idle"
    ent.speakerState = "idle"
    ent.stale = false
    snap.entertainment = ent

    var liv = LivingRoomState()
    liv.name = "客厅"
    liv.stale = false
    var c1 = LivingRoomCard()
    c1.id = "living_ac"
    c1.title = "客厅空调"
    c1.type = "control.climate"
    c1.state = "制热"
    c1.temperature = 23
    c1.hasTemperature = true
    var c2 = LivingRoomCard()
    c2.id = "living_main_light"
    c2.title = "客厅大灯"
    c2.type = "control.light"
    c2.state = "on"
    var c3 = LivingRoomCard()
    c3.id = "living_spot_light"
    c3.title = "客厅边灯"
    c3.type = "control.light"
    c3.state = "off"
    liv.cards = [c1, c2, c3]
    snap.livingRoom = liv

    return snap
}

public func buildDemoChargerRows() -> [MeterMonthRow] {
    let months = ["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"]
    let meterKwh: [Double] = [312, 286, 340, 295, 388, 79]
    let chgKwh: [Double] = [285, 261, 311, 270, 355, 72]
    let extKwh: [Double] = [45, 32, 60, 28, 52, 15]
    let costCents: [Double] = [11240, 10290, 12280, 10650, 14120, 2820]
    return months.indices.map { i in
        var row = MeterMonthRow()
        row.alias = "charger"
        row.month = months[i]
        row.meterWh = meterKwh[i] * 1000
        row.chargerWh = chgKwh[i] * 1000
        row.externalWh = extKwh[i] * 1000
        row.costCents = costCents[i]
        row.adjusted = i == 4
        return row
    }
}

public func buildDemoHomeRows() -> [MeterMonthRow] {
    let months = ["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"]
    let kwh: [Double] = [620, 680, 510, 460, 540, 110]
    let cents: [Double] = [36200, 39840, 29400, 26520, 31280, 6360]
    return months.indices.map { i in
        var row = MeterMonthRow()
        row.alias = "home"
        row.month = months[i]
        row.meterWh = kwh[i] * 1000
        row.costCents = cents[i]
        return row
    }
}

public func buildDemoProbes() -> [PathProbeResult] {
    [
        PathProbeResult(id: "lan", label: "本地直连", baseUrl: "https://demo.local", ok: true, latencyMs: 12),
        PathProbeResult(id: "edge", label: "安全加速", baseUrl: "https://edge.demo.local", ok: true, latencyMs: 34),
    ]
}

public func describePendingAction(resourceId: String, actionId: String) -> String {
    switch (resourceId, actionId) {
    case ("vehicle.primary", "ac_on"): return "正在唤醒车辆调整空调…"
    case ("vehicle.primary", "ac_off"): return "正在关闭座舱空调…"
    case ("vehicle.primary", "ac_rapid_cool"): return "正在开启极速制冷…"
    case ("vehicle.primary", "ac_rapid_heat"): return "正在开启极速制热…"
    case ("vehicle.primary", "defrost_set"): return "正在切换前窗除霜…"
    case ("vehicle.primary", "prepare_on"): return "正在启动一键备车…"
    case ("vehicle.primary", "prepare_off"): return "正在取消一键备车…"
    case ("vehicle.primary", "sentry_on"): return "正在开启哨兵守护…"
    case ("vehicle.primary", "sentry_off"): return "正在关闭哨兵守护…"
    case ("vehicle.primary", "seat_heat"): return "正在调节座椅加热…"
    case ("vehicle.primary", "seat_vent"): return "正在调节座椅通风…"
    case ("vehicle.primary", "steering_heat"): return "正在调节方向盘加热…"
    case ("vehicle.primary", "fridge_set"): return "正在调整冷暖箱状态…"
    case ("vehicle.primary", "sunshade_set"): return "正在调节电动遮阳帘…"
    case ("vehicle.primary", "refresh"): return "正在同步最新车况…"
    case ("charger.primary", "start"): return "正在启动家充桩供电…"
    case ("charger.primary", "stop"): return "正在安全停止充电…"
    case ("charger.primary", "set_target_soc"): return "正在更新目标电量上限…"
    case ("charger.primary", "set_mode"): return "正在切换充电计划模式…"
    case ("charger.primary", "guest_allow"): return "正在签发访客充电授权…"
    case ("charger.primary", "guest_deny"): return "正在收回访客授权…"
    case ("room.entertainment", "pc_power_on"): return "正在唤醒主机…"
    case ("room.entertainment", "pc_power_off"): return "正在安全关闭主机…"
    case ("room.entertainment", "scene_cinema"): return "正在切换影院氛围…"
    default: return "正在下发安全指令…"
    }
}

@discardableResult
public func applyDemoCommand(
    _ snap: inout SnapshotData,
    resourceId: String,
    actionId: String,
    paramsJson: String
) -> String {
    let params = (paramsJson.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
    let parsedTemp = jsonHasNum(params, "tempC") ? jsonNum(params, "tempC") : -1
    let parsedBool: Bool? = jsonHasBool(params, "enabled") ? jsonBool(params, "enabled") : nil
    let parsedNum: Double = jsonHasNum(params, "soc") ? jsonNum(params, "soc")
        : (jsonHasNum(params, "kwh") ? jsonNum(params, "kwh")
        : (jsonHasNum(params, "brightnessPct") ? jsonNum(params, "brightnessPct")
        : (jsonHasNum(params, "colorTempK") ? jsonNum(params, "colorTempK") : -1)))
    let parsedStr = !jsonStr(params, "mode").isEmpty ? jsonStr(params, "mode") : jsonStr(params, "cardId")

    if resourceId == "vehicle.primary" {
        switch actionId {
        case "ac_on":
            snap.vehicle.acActive = true
            snap.vehicle.rapidCool = false
            snap.vehicle.rapidHeat = false
            if parsedTemp >= 16 && parsedTemp <= 31 {
                snap.vehicle.targetTempC = parsedTemp
            }
            return String(format: "演示模式：空调已开启 (%.1f°C)", snap.vehicle.targetTempC)
        case "ac_off":
            snap.vehicle.acActive = false
            snap.vehicle.rapidCool = false
            snap.vehicle.rapidHeat = false
            return "演示模式：空调已关闭"
        case "ac_rapid_cool":
            snap.vehicle.acActive = parsedBool.map { $0 || snap.vehicle.acActive } ?? true
            snap.vehicle.rapidCool = parsedBool ?? !snap.vehicle.rapidCool
            if snap.vehicle.rapidCool { snap.vehicle.rapidHeat = false }
            return snap.vehicle.rapidCool ? "演示模式：极速制冷已开启" : "演示模式：已退出极速制冷"
        case "ac_rapid_heat":
            snap.vehicle.acActive = parsedBool.map { $0 || snap.vehicle.acActive } ?? true
            snap.vehicle.rapidHeat = parsedBool ?? !snap.vehicle.rapidHeat
            if snap.vehicle.rapidHeat { snap.vehicle.rapidCool = false }
            return snap.vehicle.rapidHeat ? "演示模式：极速制热已开启" : "演示模式：已退出极速制热"
        case "defrost_set":
            snap.vehicle.defrostActive = parsedBool ?? !snap.vehicle.defrostActive
            return snap.vehicle.defrostActive ? "演示模式：前窗除霜已开启" : "演示模式：前窗除霜已关闭"
        case "seat_vent":
            let seat = jsonStr(params, "seat", fallback: "fl")
            let level = max(0, min(3, jsonInt(params, "level", fallback: 0)))
            if seat == "fr" {
                snap.vehicle.seatVentPassenger = level
                if level > 0 { snap.vehicle.seatHeatPassenger = 0 }
            } else {
                snap.vehicle.seatVentDriver = level
                if level > 0 { snap.vehicle.seatHeatDriver = 0 }
            }
            let seatName = seat == "fr" ? "副驾" : "主驾"
            return level > 0 ? "演示模式：\(seatName)座椅通风 \(level) 挡" : "演示模式：已关闭\(seatName)座椅通风"
        case "seat_heat":
            let seat = jsonStr(params, "seat", fallback: "fl")
            let level = max(0, min(3, jsonInt(params, "level", fallback: 0)))
            if seat == "fr" {
                snap.vehicle.seatHeatPassenger = level
                if level > 0 { snap.vehicle.seatVentPassenger = 0 }
            } else {
                snap.vehicle.seatHeatDriver = level
                if level > 0 { snap.vehicle.seatVentDriver = 0 }
            }
            let seatName = seat == "fr" ? "副驾" : "主驾"
            return level > 0 ? "演示模式：\(seatName)座椅加热 \(level) 挡" : "演示模式：已关闭\(seatName)座椅加热"
        case "steering_heat":
            let fallbackLvl = snap.vehicle.steeringHeat ? 0 : 2
            let level = max(0, min(3, jsonInt(params, "level", fallback: fallbackLvl)))
            snap.vehicle.steeringHeatLevel = level
            snap.vehicle.steeringHeat = level > 0
            return snap.vehicle.steeringHeat ? "演示模式：方向盘加热 \(level) 挡" : "演示模式：方向盘加热已关闭"
        case "fridge_set":
            if jsonHasBool(params, "active") {
                snap.vehicle.fridgeActive = jsonBool(params, "active")
            }
            let mode = jsonStr(params, "mode")
            if !mode.isEmpty { snap.vehicle.fridgeMode = mode }
            if jsonHasNum(params, "targetTempC") {
                let minT = snap.vehicle.fridgeMode == "warm" ? 35 : 3
                let maxT = snap.vehicle.fridgeMode == "warm" ? 50 : 15
                let t = Double(max(minT, min(maxT, jsonInt(params, "targetTempC"))))
                snap.vehicle.fridgeTargetTempC = t
                snap.vehicle.fridgeTempC = t
                snap.vehicle.hasFridgeTemp = true
                snap.vehicle.hasFridgeTargetTemp = true
            }
            return snap.vehicle.fridgeActive
                ? "演示模式：冷暖箱\(snap.vehicle.fridgeMode == "warm" ? "制热" : "制冷") \(Int(snap.vehicle.fridgeTargetTempC.rounded()))°C"
                : "演示模式：冷暖箱已关闭"
        case "sunshade_set":
            let pos = jsonHasNum(params, "posPct")
                ? Double(max(0, min(100, jsonInt(params, "posPct"))))
                : snap.vehicle.sunshadePosPct
            snap.vehicle.hasSunshade = true
            snap.vehicle.sunshadePosPct = pos
            snap.vehicle.sunshadeOpen = pos > 0
            return pos > 0 ? "演示模式：遮阳帘已开启 \(Int(pos.rounded()))%" : "演示模式：遮阳帘已完全闭合"
        case "prepare_on":
            snap.vehicle.prepareActive = true
            snap.vehicle.acActive = true
            return "演示模式：一键备车已启动"
        case "prepare_off":
            snap.vehicle.prepareActive = false
            return "演示模式：已取消备车"
        case "sentry_on":
            snap.vehicle.sentryActive = true
            return "演示模式：哨兵守护已开启"
        case "sentry_off":
            snap.vehicle.sentryActive = false
            return "演示模式：哨兵守护已关闭"
        case "refresh":
            return "演示模式：车况已刷新（离线脱敏）"
        default:
            break
        }
    }

    if resourceId == "charger.primary" {
        switch actionId {
        case "start":
            snap.charger.charging = true
            snap.charger.statusDesc = "家充充电中"
            snap.charger.powerW = 7040
            snap.charger.powerKw = 7.04
            snap.charger.currentA = 31.0
            snap.charger.sessionKwh = 12.6
            snap.vehicle.charging = true
            snap.vehicle.chargingState = "charging"
            snap.vehicle.chargePowerKw = 7.0
            snap.vehicle.hasChargePower = true
            snap.vehicle.remainChargeMin = 52
            snap.vehicle.chargePortOpen = true
            snap.vehicle.acPlugged = true
            return "演示模式：7kW 交流充电已启动"
        case "stop":
            snap.charger.charging = false
            snap.charger.statusDesc = "谷电待命"
            snap.charger.powerW = 0
            snap.charger.powerKw = 0
            snap.charger.currentA = 0
            snap.vehicle.charging = false
            snap.vehicle.chargingState = "idle"
            snap.vehicle.chargePowerKw = 0
            snap.vehicle.remainChargeMin = 0
            return "演示模式：充电已停止"
        case "set_target_soc" where parsedNum >= 50:
            snap.charger.targetSocPct = parsedNum.rounded()
            return "演示模式：目标电量已设为 \(Int(snap.charger.targetSocPct))%"
        case "set_mode" where !parsedStr.isEmpty:
            snap.charger.mode = parsedStr
            return "演示模式：模式已切换为 \(parsedStr)"
        case "set_guest_limit" where parsedNum >= 0 && parsedNum <= 100:
            snap.charger.guestLimitKwh = parsedNum
            return "演示模式：访客限额 \(Int(parsedNum.rounded())) kWh"
        case "guest_allow":
            snap.charger.guestAllow = true
            if parsedNum >= 0 && parsedNum <= 100 {
                snap.charger.guestLimitKwh = parsedNum
            }
            return "演示模式：已授权访客充电"
        case "guest_deny":
            snap.charger.guestAllow = false
            return "演示模式：已收回访客授权"
        default:
            break
        }
    }

    if resourceId == "room.entertainment" {
        switch actionId {
        case "light_toggle":
            snap.entertainment.lightOn.toggle()
            snap.entertainment.lightingStatus = snap.entertainment.lightOn
                ? "开启 \(Int(snap.entertainment.brightnessPct.rounded()))%"
                : "已关闭"
            return snap.entertainment.lightOn ? "演示模式：吸顶灯已开" : "演示模式：吸顶灯已关"
        case "mode_select" where !parsedStr.isEmpty:
            snap.entertainment.activeMode = parsedStr
            return "演示模式：灯光模式 \(parsedStr)"
        case "light_set" where parsedNum > 0:
            if parsedNum <= 100 {
                snap.entertainment.brightnessPct = parsedNum
            } else {
                snap.entertainment.colorTempK = parsedNum
            }
            return "演示模式：灯光参数已更新"
        case "tv_power":
            let targetOn = jsonHasBool(params, "on") ? jsonBool(params, "on") : (snap.entertainment.tvState != "on")
            snap.entertainment.tvState = targetOn ? "on" : "off"
            return targetOn ? "演示模式：电视已开启" : "演示模式：电视已关闭"
        default:
            break
        }
    }

    if resourceId == "room.living_room", !parsedStr.isEmpty {
        for idx in snap.livingRoom.cards.indices where snap.livingRoom.cards[idx].id == parsedStr {
            snap.livingRoom.cards[idx].state = snap.livingRoom.cards[idx].state == "on" ? "off" : "on"
            return "演示模式：\(snap.livingRoom.cards[idx].title) 已切换"
        }
    }

    return "演示模式：操作已完成"
}

private func makeDemoRule(
    id: String,
    name: String,
    desc: String,
    category: String,
    enabled: Bool,
    trigKind: String,
    trigArg: String,
    trigNum: Double,
    conds: [(String, Double)],
    acts: [(String, String, String, String)],
    lastStatus: String,
    lastMessage: String,
    lastTsOffsetSec: Int
) -> AutomationRule {
    var r = AutomationRule()
    r.id = id
    r.name = name
    r.description = desc
    r.category = category
    r.enabled = enabled
    r.cooldownSec = 1800
    let nowSec = Int(Date().timeIntervalSince1970)
    r.lastTriggeredAt = lastTsOffsetSec > 0 ? nowSec - lastTsOffsetSec : 0
    r.lastStatus = lastStatus
    r.lastMessage = lastMessage

    var t = AutomationTrigger()
    t.kind = trigKind
    if trigKind == "schedule" {
        t.timeHhmm = trigArg
        t.weekdays = [1, 2, 3, 4, 5]
    } else if trigKind == "geofence" {
        t.zone = trigArg
    } else if trigKind == "temp_below" || trigKind == "temp_above" {
        t.thresholdC = trigNum
    } else if trigKind == "vehicle_soc_below" {
        t.socPct = trigNum
    }
    r.trigger = t
    r.conditions = conds.map { AutomationCondition(kind: $0.0, value: $0.1) }
    r.actions = acts.map { AutomationAction(resourceId: $0.0, actionId: $0.1, paramsJson: $0.2, label: $0.3) }
    return r
}

public func buildDemoAutomations() -> [AutomationRule] {
    [
        makeDemoRule(
            id: "preset_winter_commute",
            name: "冬季低温上班备车",
            desc: "工作日 07:40 若车外气温 ≤ 8°C 且停泊家中，自动一键备车并除霜",
            category: "comfort",
            enabled: true,
            trigKind: "schedule",
            trigArg: "07:40",
            trigNum: 0,
            conds: [("at_home", 0), ("outside_temp_below", 8)],
            acts: [
                ("vehicle.primary", "prepare_on", "{}", "一键备车预热"),
                ("vehicle.primary", "defrost_set", "{\"enabled\":true}", "开启前窗除霜"),
            ],
            lastStatus: "ok",
            lastMessage: "一键备车预热 已执行；开启前窗除霜 已执行",
            lastTsOffsetSec: 14400
        ),
        makeDemoRule(
            id: "preset_valley_charge",
            name: "22:00 谷电自动补能",
            desc: "进入谷电时段且已插枪、电量低于 85% 时切谷电定时并启动充电",
            category: "energy",
            enabled: true,
            trigKind: "tou_valley",
            trigArg: "",
            trigNum: 0,
            conds: [("plugged", 0), ("soc_below", 85)],
            acts: [
                ("charger.primary", "set_mode", "{\"mode\":\"谷电定时(22:00)\"}", "切谷电定时"),
                ("charger.primary", "start", "{}", "启动家充供电"),
            ],
            lastStatus: "ok",
            lastMessage: "切谷电定时 已执行；启动家充供电 已执行",
            lastTsOffsetSec: 43200
        ),
        makeDemoRule(
            id: "preset_away_sentry",
            name: "离家停泊开启哨兵",
            desc: "车辆离开家庭围栏并落锁后，自动开启哨兵守护",
            category: "security",
            enabled: true,
            trigKind: "geofence",
            trigArg: "away",
            trigNum: 0,
            conds: [("locked", 0)],
            acts: [("vehicle.primary", "sentry_on", "{}", "开启哨兵守护")],
            lastStatus: "ok",
            lastMessage: "开启哨兵守护 已执行",
            lastTsOffsetSec: 86400
        ),
        makeDemoRule(
            id: "preset_summer_cool",
            name: "高温暴晒自动降温",
            desc: "座舱温度 ≥ 36°C 且已锁车停泊时，开启极速制冷",
            category: "climate",
            enabled: false,
            trigKind: "temp_above",
            trigArg: "",
            trigNum: 36,
            conds: [("locked", 0)],
            acts: [("vehicle.primary", "ac_rapid_cool", "{\"enabled\":true}", "开启极速制冷")],
            lastStatus: "",
            lastMessage: "待命中",
            lastTsOffsetSec: 0
        ),
        makeDemoRule(
            id: "preset_home_welcome",
            name: "夜间到家开灯迎宾",
            desc: "18:00–23:30 驾车回到家中围栏，自动切换娱乐室日常灯光",
            category: "home",
            enabled: false,
            trigKind: "geofence",
            trigArg: "home",
            trigNum: 0,
            conds: [("evening_window", 0)],
            acts: [("room.entertainment", "mode_select", "{\"mode\":\"daily\"}", "娱乐室日常灯光")],
            lastStatus: "",
            lastMessage: "待命中",
            lastTsOffsetSec: 0
        ),
    ]
}

public func buildDemoAutomationRuns(_ rules: [AutomationRule]) -> [AutomationRun] {
    let nowSec = Int(Date().timeIntervalSince1970)
    return rules.enumerated().compactMap { idx, r in
        guard r.lastTriggeredAt > 0 else { return nil }
        var run = AutomationRun()
        run.id = idx + 1
        run.ruleId = r.id
        run.ruleName = r.name
        run.triggerSource = "trigger:\(r.trigger.kind)"
        run.status = r.lastStatus
        run.summary = r.lastMessage
        run.executedAt = r.lastTriggeredAt > 0 ? r.lastTriggeredAt : nowSec - (idx + 1) * 3600
        return run
    }
}

public func executeDemoAutomation(_ snap: inout SnapshotData, rule: AutomationRule, dryRun: Bool) -> String {
    let parts: [String] = rule.actions.map { act in
        let title = act.label.isEmpty ? act.actionId : act.label
        if dryRun {
            return "演练通过：\(title)"
        }
        applyDemoCommand(&snap, resourceId: act.resourceId, actionId: act.actionId, paramsJson: act.paramsJson)
        return "\(title) 已执行"
    }
    return parts.joined(separator: "；")
}
